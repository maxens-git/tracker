import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpResponse } from '@angular/common/http';
import { Observable, forkJoin, of } from 'rxjs';
import { catchError, map } from 'rxjs/operators';
import { MediaItem, TmdbGenre, UserState } from '../interfaces/media';
import { MediaListSummary, PaginatedResult, MediaListItem } from '../interfaces/list';
import { Stats, StatsListGenres } from '../interfaces/stats';
import { EpisodeSeenDto } from '../interfaces/episode';
import { Activity } from '../interfaces/activity';
import { WatchEvent } from '../interfaces/watch-event';

const API = '/api';

export interface AddListItemPayload {
  tmdbId: number;
  mediaType: string;
  posterPath?: string | null;
  title?: string | null;
  genres?: TmdbGenre[] | null;
}

export interface AddToWatchlistPayload {
  posterPath?: string | null;
  runtime?: number | null;
  title?: string | null;
  genres?: TmdbGenre[] | null;
}

export interface MarkSeenPayload {
  seen: boolean;
  posterPath?: string | null;
  runtime?: number | null;
  title?: string | null;
  genres?: TmdbGenre[] | null;
}

export interface AddWatchPayload {
  watchedAt: string;
  posterPath?: string | null;
  runtime?: number | null;
  title?: string | null;
  genres?: TmdbGenre[] | null;
}

export interface MarkSeasonSeenPayload {
  seen: boolean;
  episodeNumbers: number[];
}

export interface MarkShowSeenPayload {
  seen: boolean;
  posterPath?: string | null;
  title?: string | null;
  genres?: TmdbGenre[] | null;
  seasons: { seasonNumber: number; episodeNumbers: number[] }[];
}

export interface Settings {
  ntfyEnabled: boolean;
  ntfyUrl?: string | null;
  ntfyTopic?: string | null;
  ntfyToken?: string | null;
  notifyDaysAhead: number;
  notificationHour: number;
  notificationMinute: number;
  torrentsEnabled: boolean;
  prowlarrUrl?: string | null;
  prowlarrApiKey?: string | null;
  allDebridApiKey?: string | null;
  tmdbApiKey?: string | null;
  tmdbBaseUrl?: string | null;
  tmdbLanguage?: string | null;
  updatedAt: string;
  iosLocalNotificationsEnabled?: boolean | null;
  /** Lecture en un clic : qualité préférée (« 2160p » / « 1080p » / « 720p »), null = aucune. */
  preferredQuality?: string | null;
  /** Lecture en un clic : langue préférée (« VF » / « MULTI » / « VOSTFR »), null = aucune. */
  preferredLanguage?: string | null;
  /** Lecture web : encodeur du transcodage (« cpu » ou « vaapi » = iGPU Intel Quick Sync). */
  transcodeHardware?: 'cpu' | 'vaapi' | null;
  /** Lecture web : définition maximale d'une vidéo transcodée. */
  transcodeMaxResolution?: '1080p' | '2160p' | null;
  /** Lecteur : langue audio choisie à l'ouverture (code ISO 639-1 ou « original »), null = automatique. */
  preferredAudioLanguage?: string | null;
  /** Lecteur : langue des sous-titres (code ISO 639-1 ou « off »), null = automatique. */
  preferredSubtitleLanguage?: string | null;
}

/** Disponibilité de l'encodage matériel Intel sur le serveur. */
export interface TranscodeHardware {
  vaapiAvailable: boolean;
  device: string;
  reason: string | null;
}

export type WebSettingsUpdate = Omit<Settings, 'updatedAt' | 'iosLocalNotificationsEnabled'>;

export interface BackupImportResult {
  exportedAt: string;
  counts: Record<string, number>;
}

export interface Indexer {
  id: number;
  name: string;
}

export interface TorrentCategory {
  id: number;
  name: string;
}

export interface TorrentResult {
  title: string;
  size: number;
  seeders: number;
  leechers: number;
  indexer: string;
  magnetUrl: string;
  category: string | null;
  publishDate: string | null;
  /** Infos extraites du nom de release (résultats de recherche uniquement). */
  release?: ReleaseInfo | null;
}

export interface ReleaseInfo {
  resolution: string | null;
  hdr: boolean;
  codec: string | null;
  language: string | null;
  source: string | null;
  seasonPack: boolean;
}

export interface TorrentBookmark extends TorrentResult {
  id: number;
  addedAt: string;
}

export interface DebridFile {
  filename: string;
  size: number;
  link: string;
}

export interface DebridResult {
  files: DebridFile[];
}

export interface UnlockResult {
  directLink: string;
}

// ── Streaming & reprise de lecture ───────────────────────────────────────
export interface PlaybackProgress {
  id: number;
  tmdbId: number;
  mediaType: 'movie' | 'tv';
  seasonNumber: number | null;
  episodeNumber: number | null;
  positionSeconds: number;
  durationSeconds: number;
  magnet: string;
  fileName: string;
  title: string | null;
  posterPath: string | null;
  completed: boolean;
  updatedAt: string;
}

export interface SavePlaybackProgressPayload {
  tmdbId: number;
  mediaType: 'movie' | 'tv';
  seasonNumber?: number | null;
  episodeNumber?: number | null;
  positionSeconds: number;
  durationSeconds: number;
  magnet: string;
  fileName: string;
  title?: string | null;
  posterPath?: string | null;
  runtime?: number | null;
}

export interface SavePlaybackProgressResult {
  progress: PlaybackProgress;
  markedSeen: boolean;
}

export interface StreamResolveRequest {
  magnet: string;
  fileName?: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
}

export interface AutoPlayRequest {
  tmdbId: number;
  mediaType: 'movie' | 'tv';
  title: string;
  originalTitle?: string | null;
  year?: string | null;
  seasonNumber?: number | null;
  episodeNumber?: number | null;
}

export interface AutoPlayResult {
  magnet: string;
  releaseTitle: string;
  release: ReleaseInfo;
  stream: StreamResolveResult;
}

export interface StreamResolveResult {
  directLink: string;
  fileName: string;
  size: number;
  videoFiles: DebridFile[];
  /** Identifiant de lecture web via le serveur (ffmpeg) ; absent si le serveur ne le propose pas. */
  streamId?: string | null;
}

/** Analyse d'un fichier pour la lecture web (pistes indexées par rang dans leur type). */
export interface StreamInfo {
  streamId: string;
  duration: number;
  videoCodec: string;
  width: number;
  height: number;
  hdr: boolean;
  videoTranscoded: boolean;
  audioTracks: StreamAudioTrack[];
  subtitleTracks: StreamSubtitleTrack[];
  defaultAudio: number | null;
  defaultSubtitle: number | null;
  /** Débit moyen du fichier source (bits/s), 0 si inconnu. */
  bitrate: number;
  container: string | null;
  frameRate: number;
  /** « yuv420p10le » = 10 bits. */
  pixelFormat: string | null;
  /** Taille de l'image envoyée au navigateur (réduite en cas de transcodage 4K). */
  outputWidth: number;
  outputHeight: number;
  /** Traitement de la vidéo : copiée, transcodée par le processeur ou par l'iGPU Intel. */
  encoder: 'copy' | 'cpu' | 'vaapi';
}

/** État en direct de la conversion côté serveur. */
export interface StreamStats {
  running: boolean;
  videoCopy: boolean;
  bytesSent: number;
  elapsedSeconds: number;
  /** Durée de vidéo produite par seconde (1 = temps réel). */
  speed: number | null;
  fps: number | null;
  /** Position atteinte dans le fichier par ffmpeg. */
  reachedSeconds: number | null;
  /** Encodeur réellement utilisé (peut être « cpu » après un repli si l'iGPU a échoué). */
  encoder: 'copy' | 'cpu' | 'vaapi';
}

export interface StreamAudioTrack {
  index: number;
  codec: string;
  language: string | null;
  title: string | null;
  channels: number;
  default: boolean;
}

export interface StreamSubtitleTrack {
  index: number;
  codec: string;
  language: string | null;
  title: string | null;
  forced: boolean;
  default: boolean;
  /** Les sous-titres image (PGS, VobSub) ne sont pas lisibles sur le web. */
  textBased: boolean;
}

export interface StreamSubtitles {
  vtt: string;
  complete: boolean;
}

// ── Séances de cinéma (Allociné) ─────────────────────────────────────────
export interface Showtime {
  id: string;
  iso: string;
  date: string;
  time: string;         // "09:45"
  version: string | null; // "VO" / "VF"
  formats: string[];    // IMAX, DOLBY_CINEMA, PLF, 3D...
  isPreview: boolean;
  ticketingUrl: string | null;
}

export interface ShowtimeMovie {
  id: number | null;
  title: string;
  poster: string | null;
  runtime: string | null; // déjà formaté, ex. "2h 53min"
  genres: string[];
  url: string | null;
  shows: Showtime[];
}

export interface Theater {
  code: string;
  name: string | null;
  address: string | null;
  postalCode: string | null;
  city: string | null;
  image: string | null;
}

export interface TheaterShowtimes {
  theater: Theater;
  date: string;
  nextDate: string | null;
  movies: ShowtimeMovie[];
}

export interface FavoriteTheater {
  id: number;
  code: string;
  isActive: boolean; // coché : ses séances sont affichées (état mémorisé)
  position: number;
}

export interface TrackedMedia {
  id: number;
  tmdbId: number;
  mediaType: 'movie' | 'tv';
  title: string;
  posterPath?: string | null;
  addedAt: string;
}

export interface InProgressShow {
  showTmdbId: number;
  posterPath?: string | null;
  seenEpisodeCount: number;
  lastSeasonNumber: number;
  lastEpisodeNumber: number;
  lastWatchedAt: string;
}

export interface CalendarInfo {
  webcalUrl: string;
  httpsUrl: string;
}

export interface SystemLog {
  id: number;
  createdAt: string;
  level: 'Trace' | 'Debug' | 'Information' | 'Warning' | 'Error' | 'Critical' | string;
  category: string;
  message: string;
  exception?: string | null;
  eventId: number;
  traceId?: string | null;
  method?: string | null;
  path?: string | null;
  statusCode?: number | null;
  elapsedMs?: number | null;
}

@Injectable({ providedIn: 'root' })
export class Api {
  private http = inject(HttpClient);

  // ── User states ──────────────────────────────────────────────────────────

  states(tmdbIds: number[], type: 'movie' | 'tv'): Observable<UserState[]> {
    const ids = [...new Set(tmdbIds)].filter(id => Number.isInteger(id) && id > 0 && id <= 2147483647);
    if (!ids.length) return of([]);

    // Les filmographies peuvent dépasser la taille maximale d'une URL HTTP.
    const batches: Observable<UserState[]>[] = [];
    for (let start = 0; start < ids.length; start += 100) {
      batches.push(this.http.get<UserState[]>(`${API}/Media/states`, {
        params: { tmdbIds: ids.slice(start, start + 100).join(','), type }
      }));
    }
    return forkJoin(batches).pipe(map(results => results.flat()));
  }

  /**
   * Charge en une fois les états utilisateur (vu / aimé / listes) des films et séries
   * donnés, indexés par type et tmdbId (les deux catalogues partagent des IDs).
   * Une erreur réseau conserve le chargement des métadonnées sans état personnel.
   */
  statesByTmdbId(items: Pick<MediaItem, 'id' | 'media_type'>[]): Observable<Map<string, UserState>> {
    const movieIds = items.filter(i => i.media_type === 'movie').map(i => i.id);
    const showIds = items.filter(i => i.media_type === 'tv').map(i => i.id);

    const movieStates$ = movieIds.length ? this.states(movieIds, 'movie').pipe(catchError(() => of([]))) : of([]);
    const showStates$ = showIds.length ? this.states(showIds, 'tv').pipe(catchError(() => of([]))) : of([]);

    return forkJoin([movieStates$, showStates$]).pipe(
      map(([movieStates, showStates]) => new Map([
        ...movieStates.map(s => [mediaStateKey({ id: s.tmdbId, media_type: 'movie' }), s] as const),
        ...showStates.map(s => [mediaStateKey({ id: s.tmdbId, media_type: 'tv' }), s] as const),
      ]))
    );
  }

  markSeen(tmdbId: number, type: 'movie' | 'tv', payload: MarkSeenPayload): Observable<unknown> {
    return this.http.post(`${API}/Media/${tmdbId}/seen`, { ...payload, genres: payload.genres ?? [] }, { params: { type } });
  }

  getWatches(tmdbId: number, type: 'movie' | 'tv'): Observable<WatchEvent[]> {
    return this.http.get<WatchEvent[]>(`${API}/Media/${tmdbId}/watches`, { params: { type } })
      .pipe(map(events => events.map(normalizeWatchDate)));
  }

  addWatch(tmdbId: number, type: 'movie' | 'tv', payload: AddWatchPayload): Observable<WatchEvent> {
    return this.http.post<WatchEvent>(`${API}/Media/${tmdbId}/watches`, { ...payload, genres: payload.genres ?? [] }, { params: { type } })
      .pipe(map(normalizeWatchDate));
  }

  deleteWatch(tmdbId: number, type: 'movie' | 'tv', watchId: number): Observable<unknown> {
    return this.http.delete(`${API}/Media/${tmdbId}/watches/${watchId}`, { params: { type } });
  }

  markLiked(tmdbId: number, type: 'movie' | 'tv', liked: boolean, title?: string | null, posterPath?: string | null): Observable<unknown> {
    const params: Record<string, string> = { type };
    if (title) params['title'] = title;
    if (posterPath) params['posterPath'] = posterPath;
    return this.http.post(`${API}/Media/${tmdbId}/liked`, liked, {
      headers: { 'Content-Type': 'application/json' },
      params
    });
  }

  addToWatchlist(tmdbId: number, type: 'movie' | 'tv', payload: AddToWatchlistPayload = {}): Observable<unknown> {
    return this.http.post(`${API}/Media/${tmdbId}/watchlist`, { ...payload, genres: payload.genres ?? [] }, { params: { type } });
  }

  removeFromWatchlist(tmdbId: number, type: 'movie' | 'tv'): Observable<unknown> {
    return this.http.delete(`${API}/Media/${tmdbId}/watchlist`, { params: { type } });
  }

  // ── Episodes ─────────────────────────────────────────────────────────────

  showEpisodes(showTmdbId: number): Observable<EpisodeSeenDto[]> {
    return this.http.get<EpisodeSeenDto[]>(`${API}/Shows/${showTmdbId}/episodes`);
  }

  markShowSeen(showTmdbId: number, payload: MarkShowSeenPayload): Observable<unknown> {
    return this.http.post(`${API}/Shows/${showTmdbId}/seen`, { ...payload, genres: payload.genres ?? [] });
  }

  markSeasonSeen(showTmdbId: number, seasonNumber: number, payload: MarkSeasonSeenPayload): Observable<unknown> {
    return this.http.post(`${API}/Shows/${showTmdbId}/seasons/${seasonNumber}/seen`, payload);
  }

  /** Séries « en cours » : au moins un épisode vu, série non terminée. */
  inProgressShows(): Observable<InProgressShow[]> {
    return this.http.get<InProgressShow[]>(`${API}/Shows/in-progress`);
  }

  markEpisodeSeen(showTmdbId: number, seasonNumber: number, episodeNumber: number, seen: boolean): Observable<unknown> {
    return this.http.post(`${API}/Shows/${showTmdbId}/seasons/${seasonNumber}/episodes/${episodeNumber}/seen`, seen, {
      headers: { 'Content-Type': 'application/json' }
    });
  }

  getEpisodeWatches(showTmdbId: number, seasonNumber: number, episodeNumber: number): Observable<WatchEvent[]> {
    return this.http.get<WatchEvent[]>(`${API}/Shows/${showTmdbId}/seasons/${seasonNumber}/episodes/${episodeNumber}/watches`)
      .pipe(map(events => events.map(normalizeWatchDate)));
  }

  addEpisodeWatch(showTmdbId: number, seasonNumber: number, episodeNumber: number, watchedAt: string): Observable<WatchEvent> {
    return this.http.post<WatchEvent>(
      `${API}/Shows/${showTmdbId}/seasons/${seasonNumber}/episodes/${episodeNumber}/watches`, { watchedAt })
      .pipe(map(normalizeWatchDate));
  }

  deleteEpisodeWatch(showTmdbId: number, seasonNumber: number, episodeNumber: number, watchId: number): Observable<unknown> {
    return this.http.delete(`${API}/Shows/${showTmdbId}/seasons/${seasonNumber}/episodes/${episodeNumber}/watches/${watchId}`);
  }

  // ── Lists ────────────────────────────────────────────────────────────────

  lists(): Observable<MediaListSummary[]> {
    return this.http.get<MediaListSummary[]>(`${API}/MediaLists`);
  }

  list(id: number): Observable<MediaListSummary> {
    return this.http.get<MediaListSummary>(`${API}/MediaLists/${id}`);
  }

  listItems(id: number | 'seen' | 'liked' | 'watchlist', page = 1, type = 'all', search = ''): Observable<PaginatedResult<MediaListItem>> {
    return this.http.get<PaginatedResult<MediaListItem>>(`${API}/MediaLists/${id}/items`, { params: { page, type, search } });
  }

  addItemToList(listId: number, payload: AddListItemPayload): Observable<unknown> {
    return this.http.post(`${API}/MediaLists/${listId}/items`, payload);
  }

  removeItemFromList(listId: number, tmdbId: number, type: 'movie' | 'tv'): Observable<unknown> {
    return this.http.delete(`${API}/MediaLists/${listId}/items/${tmdbId}`, { params: { type } });
  }

  createList(dto: { name: string; description?: string }): Observable<MediaListSummary> {
    return this.http.post<MediaListSummary>(`${API}/MediaLists`, dto);
  }

  updateList(id: number, dto: { name?: string; description?: string }): Observable<unknown> {
    return this.http.put(`${API}/MediaLists/${id}`, dto);
  }

  deleteList(id: number): Observable<unknown> {
    return this.http.delete(`${API}/MediaLists/${id}`);
  }

  // ── Stats ────────────────────────────────────────────────────────────────

  stats(): Observable<Stats> {
    return this.http.get<Stats>(`${API}/Stats`);
  }

  genresByList(): Observable<StatsListGenres[]> {
    return this.http.get<StatsListGenres[]>(`${API}/Stats/genres-by-list`);
  }

  // ── Activité ─────────────────────────────────────────────────────────────

  activity(page = 1): Observable<PaginatedResult<Activity>> {
    return this.http.get<PaginatedResult<Activity>>(`${API}/Activity`, { params: { page } });
  }

  // ── Logs système ────────────────────────────────────────────────────────

  logs(page = 1, level = 'all', search = ''): Observable<PaginatedResult<SystemLog>> {
    return this.http.get<PaginatedResult<SystemLog>>(`${API}/Logs`, {
      params: { page, level, search }
    });
  }

  clearLogs(): Observable<unknown> {
    return this.http.delete(`${API}/Logs`);
  }

  // ── Réglages & sorties ─────────────────────────────────────────────────

  settings(): Observable<Settings> {
    return this.http.get<Settings>(`${API}/Settings`);
  }

  updateSettings(settings: WebSettingsUpdate): Observable<Settings> {
    return this.http.put<Settings>(`${API}/Settings`, settings);
  }

  sendTestNotification(): Observable<unknown> {
    return this.http.post(`${API}/Settings/test`, null);
  }

  // ── Sauvegarde ─────────────────────────────────────────────────────────

  exportBackup(includeLogs: boolean): Observable<HttpResponse<Blob>> {
    return this.http.get(`${API}/Backup/export`, {
      params: { includeLogs },
      responseType: 'blob',
      observe: 'response',
    });
  }

  /** Remplace toute la base par le contenu du fichier (envoyé tel quel). */
  importBackup(file: Blob): Observable<BackupImportResult> {
    return this.http.post<BackupImportResult>(`${API}/Backup/import`, file, {
      headers: { 'Content-Type': 'application/json' },
    });
  }

  // ── Recherche torrents & débridage ─────────────────────────────────────

  torrentIndexers(): Observable<Indexer[]> {
    return this.http.get<Indexer[]>(`${API}/torrents/indexers`);
  }

  torrentCategories(): Observable<TorrentCategory[]> {
    return this.http.get<TorrentCategory[]>(`${API}/torrents/categories`);
  }

  searchTorrents(query: string, indexerIds?: number[] | null, categoryId?: number | null): Observable<TorrentResult[]> {
    const params: Record<string, string | string[]> = { query };
    if (indexerIds?.length) params['indexerIds'] = indexerIds.map(String);
    if (categoryId != null) params['categoryId'] = String(categoryId);
    return this.http.get<TorrentResult[]>(`${API}/torrents/search`, { params });
  }

  debridMagnet(magnet: string): Observable<DebridResult> {
    return this.http.post<DebridResult>(`${API}/torrents/debrid`, { magnet });
  }

  unlockLink(link: string): Observable<UnlockResult> {
    return this.http.post<UnlockResult>(`${API}/torrents/unlock`, { link });
  }

  // ── Streaming & reprise de lecture ─────────────────────────────────────

  playbackProgress(tmdbId: number, type: 'movie' | 'tv'): Observable<PlaybackProgress[]> {
    return this.http.get<PlaybackProgress[]>(`${API}/playback`, { params: { tmdbId, type } });
  }

  playbackInProgress(limit = 20): Observable<PlaybackProgress[]> {
    return this.http.get<PlaybackProgress[]>(`${API}/playback/in-progress`, { params: { limit } });
  }

  savePlaybackProgress(payload: SavePlaybackProgressPayload): Observable<SavePlaybackProgressResult> {
    return this.http.put<SavePlaybackProgressResult>(`${API}/playback`, payload);
  }

  deletePlaybackProgress(id: number): Observable<void> {
    return this.http.delete<void>(`${API}/playback/${id}`);
  }

  autoPlay(request: AutoPlayRequest): Observable<AutoPlayResult> {
    return this.http.post<AutoPlayResult>(`${API}/playback/auto`, request);
  }

  resolveStream(request: StreamResolveRequest): Observable<StreamResolveResult> {
    return this.http.post<StreamResolveResult>(`${API}/playback/resolve`, request);
  }

  transcodeHardware(refresh = false): Observable<TranscodeHardware> {
    return this.http.get<TranscodeHardware>(`${API}/playback/transcoding`, { params: { refresh } });
  }

  streamInfo(streamId: string): Observable<StreamInfo> {
    return this.http.get<StreamInfo>(`${API}/playback/stream/${streamId}/info`);
  }

  /** Instant exact où démarrera le flux demandé à `time` s (image clé précédente quand la vidéo est copiée). */
  streamSeek(streamId: string, time: number): Observable<{ start: number }> {
    return this.http.get<{ start: number }>(`${API}/playback/stream/${streamId}/seek`, { params: { time } });
  }

  /** URL du flux MP4 fragmenté (lue directement par la balise vidéo). */
  streamPlayUrl(streamId: string, start: number, audio: number, play: string): string {
    const params = new URLSearchParams({ start: start.toFixed(3), audio: String(audio), play });
    return `${API}/playback/stream/${streamId}/play?${params}`;
  }

  streamStats(streamId: string, play: string): Observable<StreamStats> {
    return this.http.get<StreamStats>(`${API}/playback/stream/${streamId}/stats`, { params: { play } });
  }

  streamSubtitles(streamId: string, track: number, play: string): Observable<StreamSubtitles> {
    return this.http.get<StreamSubtitles>(`${API}/playback/stream/${streamId}/subtitles/${track}`, { params: { play } });
  }

  // ── Marque-pages torrents (persistés en base) ──────────────────────────

  torrentBookmarks(): Observable<TorrentBookmark[]> {
    return this.http.get<TorrentBookmark[]>(`${API}/torrent-bookmarks`);
  }

  addTorrentBookmark(torrent: TorrentResult): Observable<TorrentBookmark> {
    return this.http.post<TorrentBookmark>(`${API}/torrent-bookmarks`, torrent);
  }

  removeTorrentBookmark(id: number): Observable<void> {
    return this.http.delete<void>(`${API}/torrent-bookmarks/${id}`);
  }

  // ── Séances de cinéma (Allociné) ───────────────────────────────────────

  // Programme d'un cinéma pour une date (YYYY-MM-DD, défaut aujourd'hui côté serveur).
  showtimes(theater: string, date?: string | null): Observable<TheaterShowtimes> {
    const params: Record<string, string> = { theater };
    if (date) params['date'] = date;
    return this.http.get<TheaterShowtimes>(`${API}/showtimes`, { params });
  }

  // Programme de plusieurs cinémas pour une date. Une salle injoignable est simplement absente.
  multiShowtimes(codes: string[], date?: string | null): Observable<TheaterShowtimes[]> {
    const params: Record<string, string> = { theaters: codes.join(',') };
    if (date) params['date'] = date;
    return this.http.get<TheaterShowtimes[]>(`${API}/showtimes/multi`, { params });
  }

  // ── Cinémas favoris ─────────────────────────────────────────────────────

  favoriteTheaters(): Observable<FavoriteTheater[]> {
    return this.http.get<FavoriteTheater[]>(`${API}/favorite-theaters`);
  }

  addFavoriteTheater(code: string): Observable<FavoriteTheater> {
    return this.http.post<FavoriteTheater>(`${API}/favorite-theaters`, { code });
  }

  removeFavoriteTheater(id: number): Observable<void> {
    return this.http.delete<void>(`${API}/favorite-theaters/${id}`);
  }

  setFavoriteTheaterActive(id: number, isActive: boolean): Observable<void> {
    return this.http.put<void>(`${API}/favorite-theaters/${id}/active`, { isActive });
  }

  /** Médias de la watchlist pas encore sortis à leur ajout (suivi automatique côté serveur). */
  trackedMedia(): Observable<TrackedMedia[]> {
    return this.http.get<TrackedMedia[]>(`${API}/TrackedMedia`);
  }

  calendarInfo(): Observable<CalendarInfo> {
    return this.http.get<CalendarInfo>(`${API}/calendar/info`);
  }
}

// MySQL restitue les DateTime UTC sans suffixe. Le navigateur les interpréterait
// comme des heures locales, contrairement aux réponses d'ajout qui portent « Z ».
function normalizeWatchDate(event: WatchEvent): WatchEvent {
  const value = /(?:Z|[+-]\d{2}:?\d{2})$/i.test(event.watchedAt) ? event.watchedAt : `${event.watchedAt}Z`;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) ? { ...event, watchedAt: date.toISOString() } : event;
}

export function mediaStateKey(item: Pick<MediaItem, 'id' | 'media_type'>): string {
  return `${item.media_type}:${item.id}`;
}

/** Recopie les états utilisateur (vu / aimé / listes) sur chaque item, à partir de la map. */
export function withUserStates(items: MediaItem[], states: Map<string, UserState>): MediaItem[] {
  return items.map(item => {
    const s = states.get(mediaStateKey(item));
    return {
      ...item,
      seen: s?.seen ?? item.seen ?? false,
      watchCount: s?.watchCount ?? item.watchCount ?? 0,
      liked: s?.liked ?? item.liked ?? false,
      listIds: s?.listIds ?? item.listIds ?? [],
    };
  });
}
