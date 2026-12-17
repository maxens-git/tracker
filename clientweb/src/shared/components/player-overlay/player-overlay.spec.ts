import { parseVtt } from './player-overlay';

describe('parseVtt', () => {
  it('lit les cues produites par ffmpeg, en temps absolus', () => {
    const cues = parseVtt(
      'WEBVTT\n\n00:01.000 --> 00:03.000\nBonjour <i>monde</i>\n\n' +
      '01:02:03.500 --> 01:02:05.000 line:10%\n{\\an8}En haut\nsur deux lignes\n\n',
    );
    expect(cues).toEqual([
      { start: 1, end: 3, text: 'Bonjour <i>monde</i>' },
      { start: 3723.5, end: 3725, text: 'En haut\nsur deux lignes' },
    ]);
  });

  it('ignore l\'en-tête, les cues vides et les horodatages invalides', () => {
    expect(parseVtt('WEBVTT\n\n00:05.000 --> 00:04.000\nÀ l\'envers\n\n00:06.000 --> 00:07.000\n\n')).toEqual([]);
  });
});
