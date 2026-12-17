import {
  Component, DestroyRef, Input, OnChanges, SimpleChanges, computed, inject, signal,
} from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { CommonModule } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';
import { Subscription, concatMap, from, of, tap, catchError, finalize } from 'rxjs';
import { ButtonModule } from 'primeng/button';
import { InputTextModule } from 'primeng/inputtext';
import { MessageService } from 'primeng/api';
import { Api, DebridFile, PlaybackProgress, TorrentResult } from '../../services/api';
import { errorMessage } from '../../services/http-error';
import { formatTimecode, progressPercent } from '../../services/timecode';
import { PlayerService, StreamTarget, episodeCode, searchTitle } from '../../services/player';
import { SettingsState } from '../../services/settings-state';
import { ReleaseTags } from '../release-tags/release-tags';

const VIDEO_EXTENSIONS = new Set(['MKV', 'MP4', 'M4V', 'AVI', 'MOV', 'WEBM', 'TS', 'M2TS', 'WMV', 'MPG', 'MPEG']);

/** Fichiers d'une source débridée, affichés sous sa ligne. */
interface ExpandedSource {
  magnet: string;
  files: DebridFile[];
}

/**
 * Section « Regarder » d'une fiche : reprise ou lecture en un clic (le serveur choisit
 * la meilleure source en cache selon les préférences), puis « Autres sources » à la
 * demande — étiquettes lisibles, filtres, lecture d'une source précise, téléchargement
 * des fichiers sur place et copie du magnet.
 */
@Component({
  selector: 'app-watch-panel',
  standalone: true,
  imports: [CommonModule, FormsModule, RouterLink, ButtonModule, InputTextModule, ReleaseTags],
  templateUrl: './watch-panel.html',
  styleUrl: './watch-panel.scss',
})
export class WatchPanel implements OnChanges {
  private api = inject(Api);
  private messages = inject(MessageService);
  private destroyRef = inject(DestroyRef);
  private settings = inject(SettingsState);
  readonly player = inject(PlayerService);

  /** Film, ou épisode courant d'une série. */
  @Input({ required: true }) target!: StreamTarget;
  /** Position enregistrée pour cette cible. */
  @Input() progress: PlaybackProgress | null = null;

  readonly formatTimecode = formatTimecode;
  readonly preferences = computed(() =>
    [this.settings.preferredQuality(), this.settings.preferredLanguage()].filter(Boolean).join(' · '));

  // ── Autres sources ─────────────────────────────────────────────────────
  sourcesOpen = signal(false);
  query = '';
  results = signal<TorrentResult[]>([]);
  searching = signal(false);
  searched = signal(false);
  resolutionFilter = signal<string | null>(null);
  languageFilter = signal<string | null>(null);

  /** Résolutions / langues présentes dans les résultats, pour les filtres. */
  resolutions = computed(() => distinct(this.results().map(r => r.release?.resolution)));
  languages = computed(() => distinct(this.results().map(r => r.release?.language)));
  filtered = computed(() => this.results().filter(r =>
    (!this.resolutionFilter() || r.release?.resolution === this.resolutionFilter()) &&
    (!this.languageFilter() || r.release?.language === this.languageFilter())));

  // ── Téléchargement sur place ───────────────────────────────────────────
  debriding = signal<string | null>(null);
  expanded = signal<ExpandedSource | null>(null);
  private resolved = signal<Record<string, string>>({});
  unlockingLink = signal<string | null>(null);
  resolvingAll = signal(false);

  private searchRequest?: Subscription;
  private debridRequest?: Subscription;
  private unlockRequest?: Subscription;

  get isEpisode(): boolean {
    return this.target.episodeNumber != null;
  }

  get episodeLabel(): string {
    const t = this.target;
    return t.episodeNumber == null ? '' : episodeCode(t.seasonNumber ?? 0, t.episodeNumber);
  }

  get resumable(): PlaybackProgress | null {
    const p = this.progress;
    return p && !p.completed && p.positionSeconds > 5 ? p : null;
  }

  resumePercent(p: PlaybackProgress): number {
    return progressPercent(p.positionSeconds, p.durationSeconds);
  }

  ngOnChanges(changes: SimpleChanges) {
    const previous = changes['target']?.previousValue as StreamTarget | undefined;
    if (changes['target'] && (!previous || targetKey(previous) !== targetKey(this.target))) {
      // Nouvel épisode / nouveau média : les sources affichées ne valent plus.
      this.searchRequest?.unsubscribe();
      this.debridRequest?.unsubscribe();
      this.unlockRequest?.unsubscribe();
      this.results.set([]);
      this.searched.set(false);
      this.searching.set(false);
      this.debriding.set(null);
      this.collapse();
      this.resolutionFilter.set(null);
      this.languageFilter.set(null);
      this.query = this.defaultQuery();
      if (this.sourcesOpen()) this.search();
    }
  }

  // ── Lecture ────────────────────────────────────────────────────────────

  play() {
    this.player.autoPlay(this.target);
  }

  resume(fromStart = false) {
    const p = this.progress;
    if (p) this.player.resume(this.target, p, fromStart);
  }

  playSource(r: TorrentResult) {
    this.player.playSource(this.target, r.magnetUrl, { releaseTitle: r.title, release: r.release ?? null });
  }

  playFile(file: DebridFile) {
    const source = this.expanded();
    const result = this.results().find(r => r.magnetUrl === source?.magnet);
    if (!source) return;
    this.player.playSource(this.target, source.magnet, {
      fileName: file.filename, releaseTitle: result?.title ?? null, release: result?.release ?? null,
    });
  }

  // ── Recherche ──────────────────────────────────────────────────────────

  toggleSources() {
    this.sourcesOpen.update(open => !open);
    if (this.sourcesOpen() && !this.searched()) this.search();
  }

  private defaultQuery(): string {
    const t = this.target;
    const title = searchTitle(t);
    if (t.episodeNumber != null) return `${title} ${episodeCode(t.seasonNumber ?? 0, t.episodeNumber)}`;
    return [title, t.year].filter(Boolean).join(' ');
  }

  searchSeasonPack() {
    this.query = `${searchTitle(this.target)} S${String(this.target.seasonNumber ?? 0).padStart(2, '0')}`;
    this.search();
  }

  search() {
    const q = this.query.trim();
    if (!q) return;
    this.searchRequest?.unsubscribe();
    this.collapse();
    this.searching.set(true);
    this.searched.set(true);
    this.searchRequest = this.api.searchTorrents(q).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: results => { this.results.set(results); this.searching.set(false); },
      error: err => {
        this.results.set([]);
        this.searching.set(false);
        this.showError(errorMessage(err, 'Recherche impossible.'));
      },
    });
  }

  toggleFilter(kind: 'resolution' | 'language', value: string) {
    const filter = kind === 'resolution' ? this.resolutionFilter : this.languageFilter;
    filter.update(current => current === value ? null : value);
  }

  // ── Téléchargement ─────────────────────────────────────────────────────

  /** Déplie les fichiers de la source sous sa ligne (débridage AllDebrid si en cache). */
  toggleDownload(r: TorrentResult) {
    if (this.expanded()?.magnet === r.magnetUrl) {
      this.collapse();
      return;
    }
    if (this.debriding()) return;
    this.debriding.set(r.magnetUrl);
    this.debridRequest = this.api.debridMagnet(r.magnetUrl).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: result => {
        this.debriding.set(null);
        if (result.files.length === 0) {
          this.showError('Aucun fichier débridable dans ce torrent.');
          return;
        }
        this.collapse();
        // Vidéos d'abord (les plus grosses en tête), le reste (.nfo, .srt…) ensuite.
        this.expanded.set({
          magnet: r.magnetUrl,
          files: [...result.files].sort((a, b) => Number(isVideo(b)) - Number(isVideo(a)) || b.size - a.size),
        });
      },
      error: err => {
        this.debriding.set(null);
        this.showError(errorMessage(err, 'Débridage impossible.'));
      },
    });
  }

  private collapse() {
    this.unlockRequest?.unsubscribe();
    this.expanded.set(null);
    this.resolved.set({});
    this.unlockingLink.set(null);
    this.resolvingAll.set(false);
  }

  resolvedLink(file: DebridFile): string | undefined {
    return this.resolved()[file.link];
  }

  hasUnresolved(): boolean {
    return (this.expanded()?.files ?? []).some(f => !this.resolvedLink(f));
  }

  resolvedCount(): number {
    return (this.expanded()?.files ?? []).filter(f => this.resolvedLink(f)).length;
  }

  unlock(file: DebridFile) {
    if (this.unlockingLink() || this.resolvedLink(file)) return;
    this.unlockingLink.set(file.link);
    this.unlockRequest = this.api.unlockLink(file.link).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: ({ directLink }) => {
        this.resolved.update(map => ({ ...map, [file.link]: directLink }));
        this.unlockingLink.set(null);
      },
      error: err => {
        this.unlockingLink.set(null);
        this.showError(errorMessage(err, 'Impossible d’obtenir le lien de téléchargement.'));
      },
    });
  }

  /** Obtient tous les liens restants, un appel après l'autre pour ne pas saturer AllDebrid. */
  unlockAll() {
    const pending = (this.expanded()?.files ?? []).filter(f => !this.resolvedLink(f));
    if (this.unlockingLink() || this.resolvingAll() || pending.length === 0) return;

    this.resolvingAll.set(true);
    let failed = false;
    this.unlockRequest = from(pending).pipe(
      concatMap(file => {
        this.unlockingLink.set(file.link);
        return this.api.unlockLink(file.link).pipe(
          tap(({ directLink }) => this.resolved.update(map => ({ ...map, [file.link]: directLink }))),
          catchError(() => { failed = true; return of(null); }),
        );
      }),
      takeUntilDestroyed(this.destroyRef),
      finalize(() => { this.unlockingLink.set(null); this.resolvingAll.set(false); }),
    ).subscribe({
      complete: () => { if (failed) this.showError('Certains liens n’ont pas pu être obtenus.'); },
    });
  }

  copyAllLinks() {
    const links = (this.expanded()?.files ?? []).map(f => this.resolvedLink(f)).filter((l): l is string => !!l);
    if (links.length) this.copy(links.join('\n'), `${links.length} lien(s) copié(s).`);
  }

  copyLink(link: string) {
    this.copy(link, 'Lien copié.');
  }

  copyMagnet(r: TorrentResult) {
    this.copy(r.magnetUrl, 'Lien magnet copié.');
  }

  // ── Affichage ──────────────────────────────────────────────────────────

  readonly isVideo = isVideo;

  formatSize(bytes: number): string {
    if (!bytes || bytes < 0) return '—';
    const units = ['o', 'Ko', 'Mo', 'Go', 'To'];
    let value = bytes;
    let unit = 0;
    while (value >= 1024 && unit < units.length - 1) { value /= 1024; unit++; }
    return `${value.toFixed(value >= 10 || unit === 0 ? 0 : 1)} ${units[unit]}`;
  }

  /** Les noms de release n'ont pas d'espace : on autorise la coupure après les séparateurs. */
  breakable(text: string): string {
    return (text || '').replace(/[._\-+\])]/g, '$&​');
  }

  private async copy(text: string, success: string) {
    try {
      if (!navigator.clipboard) throw new Error('Clipboard unavailable');
      await navigator.clipboard.writeText(text);
      this.messages.add({ severity: 'success', summary: 'Sources', detail: success, life: 2500 });
    } catch {
      this.showError('Impossible de copier.');
    }
  }

  private showError(detail: string) {
    this.messages.add({ severity: 'error', summary: 'Sources', detail, life: 5000 });
  }
}

function isVideo(file: DebridFile): boolean {
  const dot = file.filename.lastIndexOf('.');
  return dot > 0 && VIDEO_EXTENSIONS.has(file.filename.slice(dot + 1).toUpperCase());
}

function distinct(values: (string | null | undefined)[]): string[] {
  return [...new Set(values.filter((v): v is string => !!v))];
}

function targetKey(t: StreamTarget): string {
  return `${t.mediaType}-${t.tmdbId}-${t.seasonNumber ?? 0}-${t.episodeNumber ?? 0}`;
}
