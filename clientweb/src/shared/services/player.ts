import { Injectable, inject, signal } from '@angular/core';
import { Observable, Subject, Subscription, catchError, map, of, switchMap } from 'rxjs';
import {
  Api, PlaybackProgress, ReleaseInfo, SavePlaybackProgressResult, StreamInfo, StreamResolveResult,
} from './api';
import { errorMessage } from './http-error';

/** Ce que l'on regarde : un film, ou un épisode précis d'une série. */
export interface StreamTarget {
  tmdbId: number;
  mediaType: 'movie' | 'tv';
  title: string;
  /** Titre en VO : utilisé pour chercher les sources (voir {@link searchTitle}). */
  originalTitle?: string | null;
  year: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  episodeName?: string | null;
  posterPath?: string | null;
  runtime?: number | null;
}

/** Une lecture prête : la source retenue et son lien direct. */
export interface PlayerSession {
  target: StreamTarget;
  magnet: string;
  stream: StreamResolveResult;
  startAt: number;
  releaseTitle: string | null;
  release: ReleaseInfo | null;
  /**
   * Analyse du fichier pour la lecture via le serveur (ffmpeg : son converti, pistes au choix).
   * Null → lecture du lien direct par le navigateur (serveur sans ffmpeg, analyse impossible).
   */
  info: StreamInfo | null;
}

/** Ce que le lecteur affiche avant que la vidéo ne démarre. */
export type PlayerState =
  | { kind: 'idle' }
  | { kind: 'loading'; target: StreamTarget; message: string }
  | { kind: 'error'; target: StreamTarget; message: string }
  | { kind: 'playing'; session: PlayerSession };

export function episodeCode(season: number, episode: number): string {
  return `S${String(season).padStart(2, '0')}E${String(episode).padStart(2, '0')}`;
}

/**
 * Titre à chercher : l'original s'il est en alphabet latin (les releases le reprennent :
 * « Only Murders in the Building » plutôt que le titre français), sinon le titre traduit
 * (un titre japonais ou coréen ne correspond à aucun nom de release).
 */
export function searchTitle(t: Pick<StreamTarget, 'title' | 'originalTitle'>): string {
  const original = t.originalTitle?.trim();
  return original && /^[\u0000-\u024F\u2000-\u206F\s\p{P}\p{S}]+$/u.test(original) ? original : t.title;
}

export function targetLabel(t: StreamTarget): string {
  if (t.episodeNumber == null) return t.title;
  const code = episodeCode(t.seasonNumber ?? 0, t.episodeNumber);
  return `${t.title} · ${code}${t.episodeName ? ' · ' + t.episodeName : ''}`;
}

/** Cible de lecture correspondant à une position enregistrée (reprise depuis l'accueil). */
export function targetFromProgress(p: PlaybackProgress): StreamTarget {
  return {
    tmdbId: p.tmdbId,
    mediaType: p.mediaType,
    title: p.title ?? '',
    year: null,
    seasonNumber: p.seasonNumber,
    episodeNumber: p.episodeNumber,
    posterPath: p.posterPath,
  };
}

/**
 * État global du lecteur plein écran (monté une fois dans l'app) : n'importe quelle
 * page lance une lecture — en un clic, depuis une source précise ou en reprise —
 * et le lecteur s'ouvre par-dessus, avec un état de chargement pendant la recherche.
 */
@Injectable({ providedIn: 'root' })
export class PlayerService {
  private api = inject(Api);
  private request?: Subscription;

  readonly state = signal<PlayerState>({ kind: 'idle' });

  /**
   * Épisode suivant d'une cible, fourni par la fiche de la série (qui connaît les saisons).
   * Null hors fiche : le bouton « Épisode suivant » n'est alors pas proposé.
   */
  nextEpisode: ((target: StreamTarget) => StreamTarget | null) | null = null;

  /** Chaque position enregistrée (barres de progression, état « vu » des pages). */
  readonly saved$ = new Subject<SavePlaybackProgressResult>();
  /** Fermeture du lecteur (pour rafraîchir « Continuer la lecture »). */
  readonly closed$ = new Subject<void>();

  /** Lecture en un clic : le serveur choisit la meilleure source en cache. */
  autoPlay(target: StreamTarget) {
    this.launch(target, 'Recherche de la meilleure source…',
      this.api.autoPlay({
        tmdbId: target.tmdbId,
        mediaType: target.mediaType,
        title: target.title,
        originalTitle: target.originalTitle ?? null,
        year: target.year,
        seasonNumber: target.seasonNumber ?? null,
        episodeNumber: target.episodeNumber ?? null,
      }).pipe(map(r => ({
        target, magnet: r.magnet, stream: r.stream, startAt: 0, releaseTitle: r.releaseTitle, release: r.release, info: null,
      }))));
  }

  /** Lecture d'une source choisie (et éventuellement d'un fichier précis du torrent). */
  playSource(target: StreamTarget, magnet: string, options: {
    fileName?: string | null; startAt?: number; releaseTitle?: string | null; release?: ReleaseInfo | null;
  } = {}) {
    this.launch(target, options.startAt ? 'Reprise de la lecture…' : 'Préparation de la lecture…',
      this.api.resolveStream({
        magnet,
        fileName: options.fileName ?? null,
        seasonNumber: target.seasonNumber ?? null,
        episodeNumber: target.episodeNumber ?? null,
      }).pipe(map(stream => ({
        target, magnet, stream, startAt: options.startAt ?? 0,
        releaseTitle: options.releaseTitle ?? null, release: options.release ?? null, info: null,
      }))));
  }

  /** Reprend exactement le fichier et la position enregistrés. */
  resume(target: StreamTarget, progress: PlaybackProgress, fromStart = false) {
    this.playSource(target, progress.magnet, {
      fileName: progress.fileName,
      startAt: fromStart ? 0 : progress.positionSeconds,
    });
  }

  close() {
    this.request?.unsubscribe();
    const wasOpen = this.state().kind !== 'idle';
    this.state.set({ kind: 'idle' });
    if (wasOpen) this.closed$.next();
  }

  private launch(target: StreamTarget, message: string, source$: Observable<PlayerSession>) {
    this.request?.unsubscribe();
    this.state.set({ kind: 'loading', target, message });
    this.request = source$.pipe(
      switchMap(session => {
        const streamId = session.stream.streamId;
        if (!streamId) return of(session);
        this.state.set({ kind: 'loading', target, message: 'Analyse du fichier…' });
        return this.api.streamInfo(streamId).pipe(
          map(info => ({ ...session, info })),
          // Sans analyse, on retombe sur le lien direct (le navigateur lira ce qu'il sait lire).
          catchError(() => of(session)),
        );
      }),
    ).subscribe({
      next: session => this.state.set({ kind: 'playing', session }),
      error: err => this.state.set({
        kind: 'error', target, message: errorMessage(err, 'Impossible de lancer la lecture.'),
      }),
    });
  }
}
