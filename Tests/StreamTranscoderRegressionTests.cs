using Tracker.Services;

namespace Tracker.Tests;

public class StreamTranscoderRegressionTests
{
    // Sortie ffprobe typique d'une release MULTI : HEVC 10 bits, VFF E-AC3 + VO DTS, sous-titres SRT et PGS.
    private const string MultiHevc = """
    {
      "streams": [
        { "index": 0, "codec_name": "hevc", "codec_type": "video", "width": 3840, "height": 2160, "pix_fmt": "yuv420p10le",
          "color_transfer": "smpte2084", "disposition": { "default": 1 }, "tags": { "DURATION": "01:52:03.456000000" } },
        { "index": 1, "codec_name": "eac3", "codec_type": "audio", "channels": 6, "disposition": { "default": 0 }, "tags": { "language": "fre", "title": "VFQ" } },
        { "index": 2, "codec_name": "eac3", "codec_type": "audio", "channels": 6, "disposition": { "default": 0 }, "tags": { "language": "fre", "title": "VFF" } },
        { "index": 3, "codec_name": "dts", "codec_type": "audio", "channels": 6, "disposition": { "default": 1 }, "tags": { "language": "eng" } },
        { "index": 4, "codec_name": "subrip", "codec_type": "subtitle", "disposition": { "forced": 1 }, "tags": { "language": "fre", "title": "Forcés" } },
        { "index": 5, "codec_name": "subrip", "codec_type": "subtitle", "disposition": { "default": 0 }, "tags": { "language": "fre", "title": "Complets" } },
        { "index": 6, "codec_name": "hdmv_pgs_subtitle", "codec_type": "subtitle", "tags": { "language": "eng" } },
        { "index": 7, "codec_name": "mjpeg", "codec_type": "video", "disposition": { "attached_pic": 1 } }
      ],
      "format": { "format_name": "matroska,webm" }
    }
    """;

    private const string SimpleH264 = """
    {
      "streams": [
        { "codec_name": "h264", "codec_type": "video", "width": 1920, "height": 1080, "pix_fmt": "yuv420p" },
        { "codec_name": "aac", "codec_type": "audio", "channels": 2, "disposition": { "default": 1 } }
      ],
      "format": { "duration": "2580.120000" }
    }
    """;

    [Fact]
    public void ParseProbeReadsTracksAndMkvDuration()
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);

        Assert.Equal(6723.456, probe.Duration, 3);
        Assert.Equal("hevc", probe.VideoCodec);
        Assert.True(probe.Hdr);
        Assert.False(probe.VideoCopy);
        Assert.Equal(3, probe.Audio.Count);
        Assert.Equal([0, 1, 2], probe.Audio.Select(a => a.Index));
        Assert.Equal(3, probe.Subtitles.Count);
        Assert.True(probe.Subtitles[0].Forced);
        Assert.False(probe.Subtitles[2].TextBased);
    }

    [Fact]
    public void H264EightBitIsCopiedAndAacKept()
    {
        var probe = StreamTranscoder.ParseProbe(SimpleH264);
        Assert.True(probe.VideoCopy);

        var args = StreamTranscoder.BuildArguments("https://x/y.mkv", probe, 120.5, 0, "/tmp/p", tonemap: true);
        string joined = string.Join(' ', args);
        Assert.Contains("-copyts -ss 120.5 -i https://x/y.mkv", joined);
        Assert.Contains("-output_ts_offset -120.5", joined);
        Assert.Contains("-c:v copy", joined);
        Assert.Contains("-c:a copy", joined);
        Assert.DoesNotContain("webvtt", joined);
    }

    [Fact]
    public void HevcIsTranscodedDownscaledAndTextSubtitlesExtracted()
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);
        var args = StreamTranscoder.BuildArguments("https://x/y.mkv", probe, 0, 2, "/tmp/p", tonemap: true);
        string joined = string.Join(' ', args);

        Assert.DoesNotContain("-ss", joined);
        Assert.DoesNotContain("-output_ts_offset", joined);
        Assert.Contains("-c:v libx264", joined);
        Assert.Contains("scale=1920:1080", joined);
        Assert.Contains("tonemap", joined);
        Assert.Contains("-map 0:a:2 -c:a aac", joined);
        Assert.Contains("-map 0:s:0", joined);
        Assert.Contains("-map 0:s:1", joined);
        Assert.DoesNotContain("0:s:2", joined); // PGS : image, pas convertible
    }

    [Fact]
    public void VaapiKeeps4KWhenAllowedAndTonemapsOnTheGpu()
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);
        var args = StreamTranscoder.BuildArguments("https://x/y.mkv", probe, 30, 0, "/tmp/p", tonemap: true,
            StreamTranscoder.VideoEncoder.Vaapi, maxWidth: 3840, vaapiDevice: "/dev/dri/renderD128");
        string joined = string.Join(' ', args);

        Assert.Contains("-init_hw_device vaapi=va:/dev/dri/renderD128", joined);
        Assert.Contains("-hwaccel vaapi", joined);
        Assert.True(joined.IndexOf("-hwaccel", StringComparison.Ordinal) < joined.IndexOf("-i https", StringComparison.Ordinal));
        Assert.Contains("tonemap_vaapi", joined);
        Assert.Contains("scale_vaapi=format=nv12", joined); // 4K conservée
        Assert.Contains("-c:v h264_vaapi", joined);
        Assert.Contains("-b:v 20000k", joined);
        Assert.DoesNotContain("libx264", joined);
    }

    [Fact]
    public void MaxResolutionControlsTheOutputSize()
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);
        Assert.Equal((1920, 1080), probe.OutputSize(1920));
        Assert.Equal((3840, 2160), probe.OutputSize(3840));

        string vaapi1080 = string.Join(' ', StreamTranscoder.BuildArguments("u", probe, 0, 0, "/tmp/p", true,
            StreamTranscoder.VideoEncoder.Vaapi, maxWidth: 1920));
        Assert.Contains("scale_vaapi=w=1920:h=1080:format=nv12", vaapi1080);

        string cpu4k = string.Join(' ', StreamTranscoder.BuildArguments("u", probe, 0, 0, "/tmp/p", true,
            StreamTranscoder.VideoEncoder.Cpu, maxWidth: 3840));
        Assert.DoesNotContain("-vf scale=", cpu4k);
        Assert.Contains("libx264", cpu4k);

        // Une vidéo copiée l'est quel que soit l'encodeur demandé.
        var h264 = StreamTranscoder.ParseProbe(SimpleH264);
        string copy = string.Join(' ', StreamTranscoder.BuildArguments("u", h264, 0, 0, "/tmp/p", true, StreamTranscoder.VideoEncoder.Vaapi));
        Assert.Contains("-c:v copy", copy);
        Assert.DoesNotContain("vaapi", copy);
    }

    [Theory]
    [InlineData("VF", 1, 0)]       // VFF plutôt que VFQ, + sous-titres forcés
    [InlineData("MULTI", 1, 0)]
    [InlineData("VOSTFR", 2, 1)]   // VO + sous-titres complets
    [InlineData(null, 2, 0)]       // pistes par défaut du fichier (le forcé compte)
    public void PickDefaultsFollowsPreferredLanguage(string? language, int audio, int? subtitle)
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);
        var (a, s) = StreamTranscoder.PickDefaults(probe, language);
        Assert.Equal(audio, a);
        Assert.Equal(subtitle, s);
    }

    [Theory]
    [InlineData(null, "fr", null, 1, 0)]        // audio français imposé → VFF + forcés
    [InlineData("VF", "en", null, 2, 1)]        // l'audio imposé l'emporte sur la langue de la release, sous-titres auto
    [InlineData(null, "en", "fr", 2, 1)]        // VO anglaise + sous-titres français complets
    [InlineData("VOSTFR", "fr", "fr", 1, 0)]    // audio et sous-titres dans la même langue → forcés seulement
    [InlineData("VF", null, "off", 1, null)]    // sous-titres désactivés
    [InlineData(null, "original", null, 2, 0)]  // VO
    [InlineData(null, "ja", "fr", 2, 1)]        // langue absente → audio auto
    [InlineData(null, "en", "en", 2, null)]     // sous-titres anglais en image (PGS) : non affichables
    public void PickDefaultsFollowsTrackPreferences(string? release, string? audioPref, string? subtitlePref, int audio, int? subtitle)
    {
        var probe = StreamTranscoder.ParseProbe(MultiHevc);
        var (a, s) = StreamTranscoder.PickDefaults(probe, new StreamTranscoder.TrackPreferences(release, audioPref, subtitlePref));
        Assert.Equal(audio, a);
        Assert.Equal(subtitle, s);
    }
}
