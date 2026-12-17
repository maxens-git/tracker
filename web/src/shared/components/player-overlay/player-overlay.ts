import {
  Component, DestroyRef, ElementRef, HostListener, ViewChild, computed, effect, inject, signal, untracked,
} from '@angular/core';
import { CommonModule, DOCUMENT } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { ButtonModule } from 'primeng/button';
import { MessageService } from 'primeng/api';
import { Subscription, catchError, map, of, switchMap, timer } from 'rxjs';
import { Api, StreamAudioTrack, StreamStats, StreamSubtitleTrack } from '../../services/api';
import { PlayerService, PlayerSession, StreamTarget, targetLabel, episodeCode } from '../../services/player';
import { ReleaseTags } from '../release-tags/release-tags';

/** Intervalle d'enregistrement de la position pendant la lecture. */
const SAVE_INTERVAL_MS = 10_000;
/**
 * Zone de fin (générique) : 4 % de la durée, entre 1 et 5 minutes. Même règle que le serveur
 * (PlaybackService.EndWindowSeconds) : l'épisode y est marqué vu et « Épisode suivant » apparaît
 * au même moment.
 */
export function endWindow(duration: number): number {
  return Math.min(Math.max(duration * 0.04, 60), 300);
}
/** Compte à rebours avant l'épisode suivant, une fois l'épisode terminé. */
const AUTO_NEXT_SECONDS = 8;
/** Les commandes se masquent après ce délai sans mouvement de souris pendant la lecture. */
const CONTROLS_HIDE_MS = 3000;
/** Les sous-titres sont extraits au fil de la lecture : on récupère les nouveaux à ce rythme. */
const SUBTITLE_POLL_MS = 4000;
const SKIP_SECONDS = 10;
/** Rafraîchissement du panneau d'informations. */
const STATS_POLL_MS = 1500;
/** En dessous de cette avance du serveur sur la lecture, une conversion trop lente se traduit par des saccades. */
const STARVING_LEAD_S = 15;
const STATS_KEY = 'player.stats';
const VOLUME_KEY = 'player.volume';
const MUTED_KEY = 'player.muted';

interface Cue { start: number; end: number; text: string; }

/** Ce que mesure le navigateur lui-même. */
interface BrowserStats {
  width: number;
  height: number;
  dropped: number;
  total: number;
  bufferAhead: number;
}

type Health = { level: 'ok' | 'warn' | 'bad'; message: string };

/** Affichage de l'image : entière, remplissant l'écran (rognée), étirée, ou à un ratio forcé. */
export type VideoFormat = 'fit' | 'fill' | 'stretch' | '16:9' | '4:3' | '21:9';

export const VIDEO_FORMATS: { value: VideoFormat; label: string; ratio: number | null }[] = [
  { value: 'fit', label: 'Ajuster (image entière)', ratio: null },
  { value: 'fill', label: 'Remplir l’écran (rogner)', ratio: null },
  { value: 'stretch', label: 'Étirer', ratio: null },
  { value: '16:9', label: '16:9', ratio: 16 / 9 },
  { value: '4:3', label: '4:3', ratio: 4 / 3 },
  { value: '21:9', label: '21:9 (2,39:1)', ratio: 2.39 },
];

/**
 * Lecteur plein écran, monté une fois dans l'app et piloté par {@link PlayerService}.
 *
 * Quand le serveur a analysé le fichier (`session.info`), la vidéo passe par ffmpeg : son converti en AAC,
 * piste audio au choix, sous-titres texte extraits en WebVTT. Le flux n'est pas « seekable » par le navigateur :
 * un déplacement hors de la partie déjà chargée relance le flux à la nouvelle position (`offset`), et la position
 * absolue vaut `offset + currentTime`. Sans analyse, on lit le lien direct comme avant.
 *
 * La position est envoyée toutes les 10 s, à la pause et à la fermeture, pour reprendre depuis le web ou iOS.
 */
@Component({
  selector: 'app-player-overlay',
  standalone: true,
  imports: [CommonModule, FormsModule, ButtonModule, ReleaseTags],
  templateUrl: './player-overlay.html',
  styleUrl: './player-overlay.scss',
})
export class PlayerOverlay {
  private api = inject(Api);
  private messages = inject(MessageService);
  private document = inject(DOCUMENT);
  readonly player = inject(PlayerService);

  @ViewChild('video') videoRef?: ElementRef<HTMLVideoElement>;
  @ViewChild('overlay') overlayRef?: ElementRef<HTMLElement>;

  readonly state = this.player.state;
  readonly open = computed(() => this.state().kind !== 'idle');
  readonly session = computed(() => {
    const s = this.state();
    return s.kind === 'playing' ? s.session : null;
  });
  readonly info = computed(() => this.session()?.info ?? null);
  readonly target = computed<StreamTarget | null>(() => {
    const s = this.state();
    return s.kind === 'idle' ? null : s.kind === 'playing' ? s.session.target : s.target;
  });
  readonly title = computed(() => {
    const t = this.target();
    return t ? targetLabel(t) : '';
  });
  readonly nextTarget = computed(() => {
    const t = this.target();
    return t && t.episodeNumber != null && this.player.nextEpisode ? this.player.nextEpisode(t) : null;
  });

  // ── État de lecture ──
  readonly src = signal('');
  /** Début (en secondes dans le fichier) du flux en cours ; 0 en lecture directe. */
  readonly offset = signal(0);
  /** Position absolue dans le fichier. */
  readonly position = signal(0);
  readonly bufferedEnd = signal(0);
  readonly nativeDuration = signal(0);
  readonly duration = computed(() => this.info()?.duration || this.nativeDuration());
  readonly paused = signal(true);
  readonly buffering = signal(false);
  readonly volume = signal(readNumber(VOLUME_KEY, 1));
  readonly muted = signal(readNumber(MUTED_KEY, 0) === 1);
  readonly seekPreview = signal<number | null>(null);
  readonly audio = signal(0);
  readonly subtitle = signal<number | null>(null);

  // ── Interface ──
  readonly menu = signal<'audio' | 'subtitles' | 'format' | null>(null);
  readonly formats = VIDEO_FORMATS;
  readonly videoFormat = signal<VideoFormat>('fit');
  readonly forcedRatio = computed(() => VIDEO_FORMATS.find(f => f.value === this.videoFormat())?.ratio ?? null);
  readonly controlsVisible = signal(true);
  readonly fullscreen = signal(false);
  readonly showControls = computed(() =>
    this.controlsVisible() || this.paused() || this.menu() !== null || this.seekPreview() !== null);
  readonly displayedPosition = computed(() => this.seekPreview() ?? this.position());
  readonly playedPct = computed(() => pct(this.displayedPosition(), this.duration()));
  readonly bufferedPct = computed(() => pct(this.bufferedEnd(), this.duration()));
  readonly currentAudio = computed(() => this.info()?.audioTracks.find(a => a.index === this.audio()) ?? null);

  // ── Panneau d'informations ──
  readonly statsOpen = signal(readNumber(STATS_KEY, 0) === 1);
  readonly serverStats = signal<StreamStats | null>(null);
  /** Débit reçu par le navigateur (bits/s), mesuré entre deux relevés. */
  readonly throughput = signal<number | null>(null);
  readonly browserStats = signal<BrowserStats | null>(null);
  /** Avance de ffmpeg sur la lecture (s) : ce qui est déjà converti et pas encore regardé. */
  readonly serverLead = computed(() => {
    const reached = this.serverStats()?.reachedSeconds;
    return reached == null ? null : Math.max(0, reached - this.position());
  });
  readonly health = computed<Health | null>(() => {
    const stats = this.serverStats();
    const browser = this.browserStats();
    if (this.info() && stats) {
      const lead = this.serverLead() ?? 0;
      if (stats.running && stats.speed !== null && stats.speed < 1 && lead < STARVING_LEAD_S) {
        return {
          level: 'bad',
          message: stats.videoCopy
            ? `Le fichier arrive trop lentement d'AllDebrid (${stats.speed.toFixed(2)}× le temps réel).`
            : `Le serveur ne convertit pas assez vite (${stats.speed.toFixed(2)}× le temps réel) : la lecture va saccader.`
              + (stats.encoder === 'cpu' ? ' Essayez Intel Quick Sync ou 1080p dans Réglages → Lecture web.' : ''),
        };
      }
      if (stats.running && stats.speed !== null && stats.speed < 1.2 && lead < STARVING_LEAD_S) {
        return { level: 'warn', message: `Conversion juste assez rapide (${stats.speed.toFixed(2)}×).` };
      }
    }
    if (browser && browser.total > 200 && browser.dropped / browser.total > 0.05) {
      return { level: 'warn', message: 'Le navigateur perd des images : décodage trop lourd pour cet appareil.' };
    }
    if (browser && !this.paused() && this.buffering()) return { level: 'warn', message: 'Mise en mémoire tampon…' };
    return browser || stats ? { level: 'ok', message: 'Lecture fluide.' } : null;
  });

  playbackError = signal(false);
  nearEnd = signal(false);
  countdown = signal<number | null>(null);

  private lastSavedAt = 0;
  private countdownTimer?: ReturnType<typeof setInterval>;
  private hideTimer?: ReturnType<typeof setTimeout>;
  private playId = '';
  private autoplayOnLoad = true;
  /** Lecture directe : position à rejoindre une fois les métadonnées chargées. */
  private directStartAt = 0;
  private restartRequest?: Subscription;
  private subtitlePoll?: Subscription;
  private subtitleTrack?: TextTrack;
  private subtitleTrackVideo?: HTMLVideoElement;
  private subtitleCueCount = 0;
  private statsPoll?: Subscription;
  private lastSample?: { at: number; bytes: number; playId: string };

  constructor() {
    // Bloque le défilement de la page sous le lecteur.
    effect(() => {
      this.document.body.classList.toggle('player-open', this.open());
    });
    // Chaque nouvelle vidéo repart d'un état propre.
    effect(() => {
      const session = this.session();
      untracked(() => this.begin(session));
    });
    // Relevés du panneau d'informations, seulement quand il est ouvert pendant une lecture.
    effect(() => {
      const active = this.statsOpen() && !!this.session();
      untracked(() => (active ? this.startStats() : this.stopStats()));
    });
    inject(DestroyRef).onDestroy(() => {
      this.stopStats();
      this.stopCountdown();
      this.stopSubtitles();
      this.restartRequest?.unsubscribe();
      clearTimeout(this.hideTimer);
    });
  }

  // ── Clavier / plein écran ──────────────────────────────────────────────

  @HostListener('document:keydown.escape')
  onEscape() {
    if (this.menu()) {
      this.menu.set(null);
      return;
    }
    // En plein écran natif, Échap quitte d'abord le plein écran (géré par le navigateur).
    if (this.open() && !this.document.fullscreenElement) this.close();
  }

  @HostListener('document:keydown', ['$event'])
  onKeydown(event: KeyboardEvent) {
    if (!this.session() || this.playbackError() || event.ctrlKey || event.metaKey || event.altKey) return;
    const el = event.target as HTMLElement | null;
    const tag = el?.tagName;
    if (tag === 'SELECT' || tag === 'TEXTAREA' || (tag === 'INPUT' && (el as HTMLInputElement).type !== 'range')) return;

    switch (event.key) {
      case ' ':
      case 'k':
        this.togglePlay();
        break;
      case 'ArrowLeft':
        this.skip(-SKIP_SECONDS);
        break;
      case 'ArrowRight':
        this.skip(SKIP_SECONDS);
        break;
      case 'ArrowUp':
        this.setVolume(this.volume() + 0.1);
        break;
      case 'ArrowDown':
        this.setVolume(this.volume() - 0.1);
        break;
      case 'm':
        this.toggleMute();
        break;
      case 'f':
        this.toggleFullscreen();
        break;
      case 'i':
        this.toggleStats();
        break;
      case 'z':
        this.setVideoFormat(this.videoFormat() === 'fit' ? 'fill' : 'fit');
        break;
      default:
        return;
    }
    event.preventDefault();
    this.onActivity();
  }

  @HostListener('document:fullscreenchange')
  onFullscreenChange() {
    this.fullscreen.set(!!this.document.fullscreenElement);
  }

  toggleFullscreen() {
    if (this.document.fullscreenElement) {
      this.document.exitFullscreen().catch(() => {});
    } else {
      this.overlayRef?.nativeElement.requestFullscreen?.().catch(() => {});
    }
  }

  /** Mouvement de souris / toucher : affiche les commandes, puis les masque si la lecture continue. */
  onActivity() {
    this.controlsVisible.set(true);
    clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => this.controlsVisible.set(false), CONTROLS_HIDE_MS);
  }

  close() {
    this.saveNow();
    this.videoRef?.nativeElement.pause();
    this.stopCountdown();
    this.stopSubtitles();
    this.restartRequest?.unsubscribe();
    if (this.document.fullscreenElement) this.document.exitFullscreen().catch(() => {});
    this.player.close();
  }

  // ── Démarrage / déplacement ────────────────────────────────────────────

  private begin(session: PlayerSession | null) {
    this.playbackError.set(false);
    this.nearEnd.set(false);
    this.stopCountdown();
    this.stopSubtitles();
    this.restartRequest?.unsubscribe();
    this.lastSavedAt = 0;
    this.menu.set(null);
    this.seekPreview.set(null);
    this.bufferedEnd.set(0);
    this.nativeDuration.set(0);
    this.paused.set(true);

    if (!session) {
      this.src.set('');
      return;
    }

    const info = session.info;
    const startAt = session.startAt > 0 && (!info || session.startAt < info.duration - 5) ? session.startAt : 0;
    if (info) {
      this.audio.set(info.defaultAudio ?? 0);
      this.subtitle.set(info.defaultSubtitle);
      this.restart(startAt, true);
    } else {
      this.audio.set(0);
      this.subtitle.set(null);
      this.offset.set(0);
      this.position.set(startAt);
      this.directStartAt = startAt;
      this.autoplayOnLoad = true;
      this.buffering.set(true);
      this.src.set(session.stream.directLink);
    }
  }

  /** Relance le flux serveur à la position absolue `time` (sur l'image clé précédente si la vidéo est copiée). */
  private restart(time: number, autoplay = !this.paused()) {
    const info = this.info() ?? this.session()?.info;
    if (!info) return;

    this.restartRequest?.unsubscribe();
    this.stopSubtitles();
    this.autoplayOnLoad = autoplay;
    this.buffering.set(true);
    this.playbackError.set(false);
    this.position.set(time);
    this.bufferedEnd.set(time);

    const start$ = time > 0
      ? this.api.streamSeek(info.streamId, time).pipe(map(r => r.start), catchError(() => of(time)))
      : of(0);
    this.restartRequest = start$.subscribe(start => {
      this.offset.set(start);
      this.position.set(start);
      this.bufferedEnd.set(start);
      this.playId = randomId();
      this.src.set(this.api.streamPlayUrl(info.streamId, start, this.audio(), this.playId));
      this.startSubtitles();
    });
  }

  seekTo(time: number) {
    const duration = this.duration();
    if (!Number.isFinite(time)) return;
    time = Math.max(0, duration > 0 ? Math.min(time, duration - 1) : time);
    const video = this.videoRef?.nativeElement;

    if (!this.info()) {
      if (video) video.currentTime = time;
      return;
    }

    // Dans la partie déjà reçue : déplacement instantané, sinon on relance le flux.
    const relative = time - this.offset();
    if (video && relative >= 0 && isInRanges(video.seekable, relative)) {
      video.currentTime = relative;
      this.position.set(time);
    } else {
      this.restart(time);
    }
  }

  skip(delta: number) {
    this.seekTo(this.position() + delta);
  }

  onSeekInput(event: Event) {
    this.seekPreview.set(Number((event.target as HTMLInputElement).value));
  }

  onSeekCommit(event: Event) {
    const value = Number((event.target as HTMLInputElement).value);
    this.seekPreview.set(null);
    this.seekTo(value);
  }

  togglePlay() {
    if (this.menu()) {
      this.menu.set(null);
      return;
    }
    const video = this.videoRef?.nativeElement;
    if (!video) return;
    if (video.paused) video.play().catch(() => {});
    else video.pause();
  }

  // ── Volume ─────────────────────────────────────────────────────────────

  setVolume(value: number) {
    const v = Math.min(1, Math.max(0, Math.round(value * 100) / 100));
    const video = this.videoRef?.nativeElement;
    this.volume.set(v);
    this.muted.set(v === 0);
    if (video) {
      video.volume = v;
      video.muted = v === 0;
    }
    this.persistVolume();
  }

  onVolumeInput(event: Event) {
    this.setVolume(Number((event.target as HTMLInputElement).value));
  }

  toggleMute() {
    const video = this.videoRef?.nativeElement;
    const muted = !this.muted();
    // Remettre le son alors que le volume est à 0 n'aurait aucun effet : on remonte à un niveau audible.
    if (!muted && this.volume() === 0) this.volume.set(0.5);
    this.muted.set(muted);
    if (video) {
      video.muted = muted;
      video.volume = this.volume();
    }
    this.persistVolume();
  }

  private persistVolume() {
    try {
      localStorage.setItem(VOLUME_KEY, String(this.volume()));
      localStorage.setItem(MUTED_KEY, this.muted() ? '1' : '0');
    } catch { /* stockage indisponible : réglage non mémorisé */ }
  }

  // ── Pistes ─────────────────────────────────────────────────────────────

  setVideoFormat(format: VideoFormat) {
    this.menu.set(null);
    this.videoFormat.set(format);
  }

  toggleMenu(menu: 'audio' | 'subtitles' | 'format') {
    this.menu.set(this.menu() === menu ? null : menu);
  }

  setAudio(index: number) {
    this.menu.set(null);
    if (index === this.audio()) return;
    this.audio.set(index);
    // La piste audio fait partie du flux : on le relance à la position courante.
    this.restart(this.position());
  }

  setSubtitle(index: number | null) {
    this.menu.set(null);
    if (index === this.subtitle()) return;
    this.subtitle.set(index);
    // Toutes les pistes texte sont extraites en parallèle : pas besoin de relancer la vidéo.
    this.startSubtitles();
  }

  audioLabel(a: StreamAudioTrack): string {
    const parts = [languageName(a.language), a.title, a.codec.toUpperCase() + channelsLabel(a.channels)];
    return dedupe(parts).join(' · ') || `Piste ${a.index + 1}`;
  }

  subtitleLabel(s: StreamSubtitleTrack): string {
    const parts = [languageName(s.language), s.title, s.forced ? 'forcés' : null];
    const label = dedupe(parts).join(' · ') || `Piste ${s.index + 1}`;
    return s.textBased ? label : `${label} (image, non disponible)`;
  }

  // ── Informations ───────────────────────────────────────────────────────

  toggleStats() {
    const open = !this.statsOpen();
    this.statsOpen.set(open);
    try {
      localStorage.setItem(STATS_KEY, open ? '1' : '0');
    } catch { /* stockage indisponible */ }
  }

  private startStats() {
    this.stopStats();
    this.statsPoll = timer(0, STATS_POLL_MS).pipe(
      switchMap(() => {
        this.sampleBrowser();
        const info = this.info();
        const playId = this.playId;
        if (!info || !playId) return of(null);
        return this.api.streamStats(info.streamId, playId).pipe(
          map(stats => ({ stats, playId })),
          catchError(() => of(null)),
        );
      }),
    ).subscribe(result => {
      if (!result || result.playId !== this.playId) {
        if (!this.info()) this.serverStats.set(null);
        return;
      }
      const now = Date.now();
      const previous = this.lastSample;
      if (previous && previous.playId === result.playId && now > previous.at) {
        const bits = (result.stats.bytesSent - previous.bytes) * 8;
        // Débit nul quand le navigateur a assez d'avance et ne lit plus : on l'affiche tel quel.
        this.throughput.set(Math.max(0, bits / ((now - previous.at) / 1000)));
      } else {
        this.throughput.set(result.stats.elapsedSeconds > 0 ? (result.stats.bytesSent * 8) / result.stats.elapsedSeconds : null);
      }
      this.lastSample = { at: now, bytes: result.stats.bytesSent, playId: result.playId };
      this.serverStats.set(result.stats);
    });
  }

  private stopStats() {
    this.statsPoll?.unsubscribe();
    this.statsPoll = undefined;
    this.lastSample = undefined;
    this.serverStats.set(null);
    this.throughput.set(null);
    this.browserStats.set(null);
  }

  private sampleBrowser() {
    const video = this.videoRef?.nativeElement;
    if (!video || !video.videoWidth) {
      this.browserStats.set(null);
      return;
    }
    const quality = video.getVideoPlaybackQuality?.();
    this.browserStats.set({
      width: video.videoWidth,
      height: video.videoHeight,
      dropped: quality?.droppedVideoFrames ?? 0,
      total: quality?.totalVideoFrames ?? 0,
      bufferAhead: Math.max(0, this.bufferedEnd() - this.position()),
    });
  }

  resolutionLabel(width: number, height: number): string {
    if (!width || !height) return '—';
    const name = width >= 3200 || height >= 2000 ? '2160p'
      : width >= 1800 || height >= 1000 ? '1080p'
      : width >= 1200 || height >= 700 ? '720p'
      : `${height}p`;
    return `${width}×${height} (${name})`;
  }

  bitDepth(pixelFormat: string | null): string {
    if (!pixelFormat) return '';
    const match = /p(1[02])/.exec(pixelFormat);
    return match ? `${match[1]} bits` : '8 bits';
  }

  formatBitrate(bitsPerSecond: number | null | undefined): string {
    if (bitsPerSecond == null || !Number.isFinite(bitsPerSecond)) return '—';
    if (bitsPerSecond >= 1_000_000) return `${(bitsPerSecond / 1_000_000).toFixed(1)} Mb/s`;
    return `${Math.round(bitsPerSecond / 1000)} kb/s`;
  }

  sourceVideoLabel(): string {
    const i = this.info();
    if (!i) return '—';
    return dedupe([
      this.resolutionLabel(i.width, i.height),
      i.videoCodec.toUpperCase(),
      this.bitDepth(i.pixelFormat),
      i.hdr ? 'HDR' : null,
      i.frameRate ? `${+i.frameRate.toFixed(3)} i/s` : null,
    ]).join(' · ');
  }

  sourceFileLabel(): string {
    const s = this.session();
    const i = this.info();
    if (!s) return '—';
    return dedupe([
      i?.container ? containerName(i.container) : null,
      this.formatSize(s.stream.size),
      i?.bitrate ? `${this.formatBitrate(i.bitrate)} en moyenne` : null,
    ]).join(' · ');
  }

  outputVideoLabel(): string {
    const i = this.info();
    if (!i) return 'Lien direct AllDebrid, sans conversion';
    if (!i.videoTranscoded) return 'H.264 copié tel quel (aucune perte, peu de charge serveur)';
    // L'encodeur réel peut différer de celui prévu (repli sur le processeur si l'iGPU a échoué).
    const encoder = this.serverStats()?.encoder ?? i.encoder;
    const by = encoder === 'vaapi' ? 'par l’iGPU Intel (Quick Sync)' : 'par le processeur';
    return `Transcodé en H.264 ${this.resolutionLabel(i.outputWidth, i.outputHeight)}${i.hdr ? ', HDR → SDR' : ''}, ${by}`;
  }

  outputAudioLabel(): string {
    const a = this.currentAudio();
    if (!a) return '—';
    return a.codec === 'aac'
      ? `AAC${channelsLabel(a.channels)} copié tel quel`
      : `AAC stéréo 192 kb/s (converti depuis ${a.codec.toUpperCase()}${channelsLabel(a.channels)})`;
  }

  // ── Sous-titres ────────────────────────────────────────────────────────

  private startSubtitles() {
    this.stopSubtitles();
    const info = this.info();
    const track = this.subtitle();
    if (!info || track === null || !this.playId) return;

    const playId = this.playId;
    this.subtitlePoll = timer(0, SUBTITLE_POLL_MS).pipe(
      switchMap(() => this.api.streamSubtitles(info.streamId, track, playId).pipe(catchError(() => of(null)))),
    ).subscribe(result => {
      if (!result || playId !== this.playId || track !== this.subtitle()) return;
      this.addCues(parseVtt(result.vtt));
      if (result.complete) this.subtitlePoll?.unsubscribe();
    });
  }

  private stopSubtitles() {
    this.subtitlePoll?.unsubscribe();
    this.subtitlePoll = undefined;
    this.subtitleCueCount = 0;
    const track = this.subtitleTrack;
    if (track?.cues) {
      for (const cue of Array.from(track.cues)) track.removeCue(cue);
    }
  }

  /** Ajoute les nouvelles cues (temps absolus du fichier) sur la piste de la vidéo, ramenées au flux courant. */
  private addCues(cues: Cue[]) {
    const track = this.textTrack();
    if (!track) return;
    const offset = this.offset();
    for (const cue of cues.slice(this.subtitleCueCount)) {
      const end = cue.end - offset;
      if (end <= 0) continue;
      track.addCue(new VTTCue(Math.max(0, cue.start - offset), end, cue.text));
    }
    this.subtitleCueCount = cues.length;
  }

  private textTrack(): TextTrack | null {
    const video = this.videoRef?.nativeElement;
    if (!video) return null;
    if (this.subtitleTrack && this.subtitleTrackVideo === video) return this.subtitleTrack;
    this.subtitleTrack = video.addTextTrack('subtitles', 'Sous-titres');
    this.subtitleTrack.mode = 'showing';
    this.subtitleTrackVideo = video;
    return this.subtitleTrack;
  }

  // ── Événements vidéo ───────────────────────────────────────────────────

  onLoadedMetadata() {
    const video = this.videoRef?.nativeElement;
    if (!video) return;
    video.volume = this.volume();
    video.muted = this.muted();

    if (!this.info()) {
      this.nativeDuration.set(Number.isFinite(video.duration) ? video.duration : 0);
      if (this.directStartAt > 0 && this.directStartAt < video.duration - 5) video.currentTime = this.directStartAt;
      this.directStartAt = 0;
    }
    if (this.autoplayOnLoad) {
      video.play().catch(() => { /* lecture auto bloquée : l'utilisateur clique sur lecture */ });
    }
  }

  onTimeUpdate() {
    const video = this.videoRef?.nativeElement;
    if (!video || !this.src()) return;
    this.position.set(this.offset() + video.currentTime);
    this.updateBuffered();
    const duration = this.duration();
    const nearEnd = duration > 0 && duration - this.position() <= endWindow(duration);
    // Entrée dans la zone de fin : enregistrement immédiat, pour que « vu » arrive avec
    // la proposition d'épisode suivant.
    const enteredEnd = nearEnd && !this.nearEnd();
    this.nearEnd.set(nearEnd);
    if (enteredEnd || Date.now() - this.lastSavedAt >= SAVE_INTERVAL_MS) this.saveNow();
  }

  updateBuffered() {
    const video = this.videoRef?.nativeElement;
    if (!video) return;
    const ranges = video.buffered;
    let end = 0;
    for (let i = 0; i < ranges.length; i++) {
      if (ranges.start(i) <= video.currentTime + 1) end = Math.max(end, ranges.end(i));
    }
    this.bufferedEnd.set(this.offset() + end);
  }

  onPlayState() {
    const video = this.videoRef?.nativeElement;
    if (!video) return;
    this.paused.set(video.paused);
    if (video.paused) this.saveNow();
    else this.onActivity();
  }

  onVolumeChange() {
    const video = this.videoRef?.nativeElement;
    if (!video) return;
    this.volume.set(video.volume);
    this.muted.set(video.muted);
  }

  onEnded() {
    this.paused.set(true);
    this.saveNow();
    if (this.nextTarget()) this.startCountdown();
  }

  onVideoError() {
    // Changer de source déclenche une erreur sur l'ancienne : seule celle du flux courant compte.
    if (!this.src()) return;
    this.buffering.set(false);
    this.playbackError.set(true);
  }

  /** Relance la lecture au même endroit (nouvelle résolution du lien : utile si la session a expiré). */
  retry() {
    const s = this.session();
    if (!s) return;
    this.player.playSource(s.target, s.magnet, {
      fileName: s.stream.fileName, startAt: this.position(), releaseTitle: s.releaseTitle, release: s.release,
    });
  }

  /** Change de fichier dans le même torrent (ex. mauvais épisode détecté). */
  switchFile(fileName: string) {
    const session = this.session();
    if (!session || fileName === session.stream.fileName) return;
    this.saveNow();
    this.player.playSource(session.target, session.magnet, {
      fileName, releaseTitle: session.releaseTitle, release: session.release,
    });
  }

  playNext() {
    const next = this.nextTarget();
    if (!next) return;
    this.saveNow();
    this.stopCountdown();
    this.player.autoPlay(next);
  }

  nextLabel(): string {
    const next = this.nextTarget();
    return next ? episodeCode(next.seasonNumber ?? 0, next.episodeNumber ?? 0) : '';
  }

  private startCountdown() {
    this.stopCountdown();
    this.countdown.set(AUTO_NEXT_SECONDS);
    this.countdownTimer = setInterval(() => {
      const left = (this.countdown() ?? 0) - 1;
      if (left <= 0) this.playNext();
      else this.countdown.set(left);
    }, 1000);
  }

  stopCountdown() {
    if (this.countdownTimer) clearInterval(this.countdownTimer);
    this.countdownTimer = undefined;
    this.countdown.set(null);
  }

  /** Enregistre la position courante (silencieux en cas d'échec : on réessaiera au prochain tick). */
  saveNow() {
    const session = this.session();
    const duration = this.duration();
    const position = this.position();
    if (!session || !Number.isFinite(duration) || duration <= 0 || position < 1) return;

    this.lastSavedAt = Date.now();
    const t = session.target;
    this.api.savePlaybackProgress({
      tmdbId: t.tmdbId,
      mediaType: t.mediaType,
      seasonNumber: t.seasonNumber ?? null,
      episodeNumber: t.episodeNumber ?? null,
      positionSeconds: Math.floor(position),
      durationSeconds: Math.floor(duration),
      magnet: session.magnet,
      fileName: session.stream.fileName,
      title: t.title,
      posterPath: t.posterPath ?? null,
      runtime: t.runtime ?? null,
    }).subscribe({
      next: result => {
        this.player.saved$.next(result);
        if (result.markedSeen) {
          this.messages.add({ severity: 'success', summary: 'Lecture', detail: 'Marqué comme vu.', life: 3000 });
        }
      },
      error: () => { this.lastSavedAt = 0; },
    });
  }

  // ── Actions sur le fichier ─────────────────────────────────────────────

  vlcLink(url: string): string {
    return `vlc://${url}`;
  }

  async copyLink(url: string) {
    try {
      await navigator.clipboard.writeText(url);
      this.messages.add({ severity: 'success', summary: 'Lecture', detail: 'Lien copié.', life: 2500 });
    } catch {
      this.messages.add({ severity: 'error', summary: 'Lecture', detail: 'Impossible de copier le lien.', life: 4000 });
    }
  }

  formatSize(bytes: number): string {
    if (!bytes || bytes < 0) return '—';
    const units = ['o', 'Ko', 'Mo', 'Go', 'To'];
    let value = bytes;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) { value /= 1024; unit++; }
    return `${value.toFixed(value >= 10 || unit === 0 ? 0 : 1)} ${units[unit]}`;
  }

  formatTime(seconds: number): string {
    if (!Number.isFinite(seconds) || seconds < 0) seconds = 0;
    const s = Math.floor(seconds % 60);
    const m = Math.floor(seconds / 60) % 60;
    const h = Math.floor(seconds / 3600);
    const mm = h > 0 ? String(m).padStart(2, '0') : String(m);
    return `${h > 0 ? h + ':' : ''}${mm}:${String(s).padStart(2, '0')}`;
  }
}

// ── Utilitaires ──────────────────────────────────────────────────────────

function pct(value: number, total: number): number {
  return total > 0 ? Math.min(100, Math.max(0, (value / total) * 100)) : 0;
}

function isInRanges(ranges: TimeRanges, time: number): boolean {
  for (let i = 0; i < ranges.length; i++) {
    if (time >= ranges.start(i) && time <= ranges.end(i)) return true;
  }
  return false;
}

function randomId(): string {
  return globalThis.crypto?.randomUUID?.() ?? `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`;
}

function readNumber(key: string, fallback: number): number {
  try {
    const raw = localStorage.getItem(key);
    const value = raw === null ? NaN : Number(raw);
    return Number.isFinite(value) ? value : fallback;
  } catch {
    return fallback;
  }
}

/** Codes ISO 639-2/B (utilisés par le MKV) → 639-1 compris par Intl.DisplayNames. */
const BIBLIOGRAPHIC: Record<string, string> = {
  fre: 'fr', ger: 'de', chi: 'zh', dut: 'nl', cze: 'cs', gre: 'el', per: 'fa', rum: 'ro', slo: 'sk',
  alb: 'sq', arm: 'hy', baq: 'eu', bur: 'my', geo: 'ka', ice: 'is', mac: 'mk', mao: 'mi', may: 'ms', tib: 'bo', wel: 'cy',
};

let displayNames: Intl.DisplayNames | null | undefined;

function languageName(code: string | null): string | null {
  if (!code) return null;
  if (displayNames === undefined) {
    try {
      displayNames = new Intl.DisplayNames(['fr'], { type: 'language' });
    } catch {
      displayNames = null;
    }
  }
  const normalized = BIBLIOGRAPHIC[code.toLowerCase()] ?? code;
  try {
    const name = displayNames?.of(normalized);
    if (name && name.toLowerCase() !== normalized.toLowerCase()) return name.charAt(0).toUpperCase() + name.slice(1);
  } catch { /* code inconnu */ }
  return code.toUpperCase();
}

function containerName(format: string): string {
  switch (format) {
    case 'matroska': return 'MKV';
    case 'mov': return 'MP4';
    case 'mpegts': return 'TS';
    default: return format.toUpperCase();
  }
}

function channelsLabel(channels: number): string {
  switch (channels) {
    case 0: return '';
    case 1: return ' mono';
    case 2: return ' stéréo';
    case 6: return ' 5.1';
    case 8: return ' 7.1';
    default: return ` ${channels} canaux`;
  }
}

function dedupe(parts: (string | null)[]): string[] {
  const seen = new Set<string>();
  return parts.filter((p): p is string => {
    if (!p) return false;
    const key = p.trim().toLowerCase();
    if (!key || seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

/** Lecture minimale du WebVTT produit par ffmpeg (horodatages + texte, réglages de position ignorés). */
export function parseVtt(text: string): Cue[] {
  const cues: Cue[] = [];
  for (const block of text.replace(/\r\n/g, '\n').split(/\n{2,}/)) {
    const lines = block.split('\n');
    const timing = lines.findIndex(l => l.includes('-->'));
    if (timing < 0) continue;
    const match = /^\s*(\S+)\s+-->\s+(\S+)/.exec(lines[timing]);
    if (!match) continue;
    const start = parseTimestamp(match[1]);
    const end = parseTimestamp(match[2]);
    // Balises ASS résiduelles ({\an8}, {\i1}…) : non gérées par le navigateur.
    const body = lines.slice(timing + 1).join('\n').replace(/\{\\[^}]*\}/g, '').trim();
    if (body && Number.isFinite(start) && Number.isFinite(end) && end > start) cues.push({ start, end, text: body });
  }
  return cues;
}

function parseTimestamp(value: string): number {
  return value.split(':').reduce((total, part) => total * 60 + Number(part), 0);
}
