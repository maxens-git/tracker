import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpParams } from '@angular/common/http';
import { Observable, of } from 'rxjs';
import { catchError, map } from 'rxjs/operators';
import { environment } from '../../environments/environment';

/** Une note agrégée par MDBList (IMDb, Rotten Tomatoes, Metacritic…). */
export interface ExternalRating {
  source: RatingSource;
  label: string;
  /** Valeur affichée, déjà formatée dans l'échelle native de la source. */
  display: string;
  /** Note ramenée sur 100, pour colorer / comparer. */
  score: number | null;
  votes: number | null;
  /** Nombre de votes abrégé (« 2,7 M votes »), null si inconnu. */
  votesDisplay: string | null;
  url: string | null;
  /** Logo monochrome de la source (public/ratings), null si aucun. */
  icon: string | null;
}

export type RatingSource =
  | 'imdb' | 'tomatoes' | 'popcorn' | 'metacritic' | 'metacriticuser'
  | 'letterboxd' | 'trakt' | 'rogerebert' | 'myanimelist';

interface MdblistRating {
  source: string;
  value: number | null;
  score: number | null;
  votes: number | null;
  url: string | number | null;
}

interface MdblistResponse {
  ids?: { imdb?: string | null; trakt?: number | null };
  ratings?: MdblistRating[];
}

/** Ordre d'affichage + libellé + mise en forme native de chaque source retenue. */
/** Logos Simple Icons servis depuis public/ratings (pas de logo pour Roger Ebert). */
const ICONS: Partial<Record<RatingSource, string>> = {
  imdb: 'imdb', tomatoes: 'rottentomatoes', popcorn: 'rottentomatoes',
  metacritic: 'metacritic', metacriticuser: 'metacritic',
  letterboxd: 'letterboxd', trakt: 'trakt', myanimelist: 'myanimelist',
};

const SOURCES: { source: RatingSource; label: string; format: (r: MdblistRating) => string; link: (r: MdblistRating, ids: MdblistResponse['ids'], type: 'movie' | 'tv') => string | null }[] = [
  { source: 'imdb', label: 'IMDb', format: r => r.value!.toFixed(1),
    link: (_r, ids) => ids?.imdb ? `https://www.imdb.com/title/${ids.imdb}/` : null },
  { source: 'tomatoes', label: 'Rotten Tomatoes', format: r => `${Math.round(r.value!)}%`,
    link: r => typeof r.url === 'string' && r.url ? `https://www.rottentomatoes.com${r.url}` : null },
  { source: 'popcorn', label: 'RT Public', format: r => `${Math.round(r.value!)}%`,
    link: r => typeof r.url === 'string' && r.url ? `https://www.rottentomatoes.com${r.url}` : null },
  { source: 'metacritic', label: 'Metacritic', format: r => `${Math.round(r.value!)}`,
    link: (r, _ids, type) => typeof r.url === 'string' && r.url
      ? `https://www.metacritic.com/${type === 'movie' ? 'movie' : 'tv'}${r.url}` : null },
  { source: 'metacriticuser', label: 'Metacritic Public', format: r => r.value!.toFixed(1),
    link: (r, _ids, type) => typeof r.url === 'string' && r.url
      ? `https://www.metacritic.com/${type === 'movie' ? 'movie' : 'tv'}${r.url}` : null },
  { source: 'letterboxd', label: 'Letterboxd', format: r => r.value!.toFixed(1),
    link: r => typeof r.url === 'string' && r.url ? `https://letterboxd.com${r.url}` : null },
  { source: 'trakt', label: 'Trakt', format: r => `${Math.round(r.value!)}%`,
    link: (_r, ids, type) => ids?.trakt ? `https://trakt.tv/${type === 'movie' ? 'movies' : 'shows'}/${ids.trakt}` : null },
  { source: 'rogerebert', label: 'Roger Ebert', format: r => `${r.value!.toFixed(1)}/4`,
    link: r => typeof r.url === 'string' && r.url ? `https://www.rogerebert.com/reviews/${r.url}` : null },
  { source: 'myanimelist', label: 'MyAnimeList', format: r => r.value!.toFixed(2), link: () => null },
];

/** Notes externes via MDBList (https://mdblist.com/api). Toute erreur → liste vide. */
@Injectable({ providedIn: 'root' })
export class MdblistService {
  private http = inject(HttpClient);

  ratings(tmdbId: number, type: 'movie' | 'tv'): Observable<ExternalRating[]> {
    const key = environment.mdblistApiKey;
    if (!key) return of([]);
    const kind = type === 'movie' ? 'movie' : 'show';
    return this.http.get<MdblistResponse>(`${environment.mdblistBaseUrl}/tmdb/${kind}/${tmdbId}`, {
      params: new HttpParams().set('apikey', key),
    }).pipe(
      map(res => toRatings(res, type)),
      catchError(() => of<ExternalRating[]>([])),
    );
  }
}

const COMPACT = new Intl.NumberFormat('fr-FR', { notation: 'compact', maximumFractionDigits: 1 });

/** « 2,7 M votes », « 250 votes », « 1 vote » ; null si le nombre est inconnu ou nul. */
export function formatVotes(votes: number | null | undefined): string | null {
  if (!votes || votes <= 0) return null;
  return `${COMPACT.format(votes)} vote${votes > 1 ? 's' : ''}`;
}

export function toRatings(res: MdblistResponse | null | undefined, type: 'movie' | 'tv'): ExternalRating[] {
  const bySource = new Map((res?.ratings ?? []).map(r => [r.source, r]));
  const out: ExternalRating[] = [];
  for (const def of SOURCES) {
    const r = bySource.get(def.source);
    if (!r || r.value == null || !(r.value > 0)) continue;
    out.push({
      source: def.source,
      label: def.label,
      display: def.format(r),
      score: r.score ?? null,
      votes: r.votes ?? null,
      votesDisplay: formatVotes(r.votes),
      url: def.link(r, res?.ids, type),
      icon: ICONS[def.source] ? `ratings/${ICONS[def.source]}.svg` : null,
    });
  }
  return out;
}
