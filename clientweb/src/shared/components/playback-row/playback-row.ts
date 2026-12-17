import { Component, DestroyRef, OnInit, inject, signal } from '@angular/core';
import { takeUntilDestroyed } from '@angular/core/rxjs-interop';
import { CommonModule } from '@angular/common';
import { MessageService } from 'primeng/api';
import { Api, PlaybackProgress } from '../../services/api';
import { PlayerService, episodeCode, targetFromProgress } from '../../services/player';
import { posterUrl } from '../../services/tmdb-image';
import { progressPercent } from '../../services/timecode';
import { errorMessage } from '../../services/http-error';

/**
 * « Continuer la lecture » : films et épisodes commencés en streaming (web ou iOS),
 * les plus récents d'abord. Un clic reprend la lecture au bon moment, sans passer par la fiche.
 */
@Component({
  selector: 'app-playback-row',
  standalone: true,
  imports: [CommonModule],
  templateUrl: './playback-row.html',
  styleUrl: './playback-row.scss',
})
export class PlaybackRow implements OnInit {
  private api = inject(Api);
  private player = inject(PlayerService);
  private messages = inject(MessageService);
  private destroyRef = inject(DestroyRef);

  items = signal<PlaybackProgress[]>([]);

  ngOnInit() {
    this.load();
    // Positions mises à jour en direct, et liste rechargée à la fermeture du lecteur
    // (un média terminé en sort, un nouveau y entre).
    this.player.closed$.pipe(takeUntilDestroyed(this.destroyRef)).subscribe(() => this.load());
  }

  private load() {
    this.api.playbackInProgress(20).pipe(takeUntilDestroyed(this.destroyRef)).subscribe({
      next: items => this.items.set(items),
      error: () => { /* rangée optionnelle : on la masque simplement */ },
    });
  }

  resume(p: PlaybackProgress) {
    this.player.resume(targetFromProgress(p), p);
  }

  remove(p: PlaybackProgress, event: Event) {
    event.stopPropagation();
    const previous = this.items();
    this.items.update(list => list.filter(i => i.id !== p.id));
    this.api.deletePlaybackProgress(p.id).subscribe({
      error: err => {
        this.items.set(previous);
        this.messages.add({ severity: 'error', summary: 'Lecture', detail: errorMessage(err, 'Impossible de retirer cette lecture.'), life: 4000 });
      },
    });
  }

  poster(p: PlaybackProgress): string | null {
    return posterUrl(p.posterPath, 'w342');
  }

  label(p: PlaybackProgress): string | null {
    return p.episodeNumber != null ? episodeCode(p.seasonNumber ?? 0, p.episodeNumber) : null;
  }

  percent(p: PlaybackProgress): number {
    return progressPercent(p.positionSeconds, p.durationSeconds);
  }

  remaining(p: PlaybackProgress): string {
    const minutes = Math.max(1, Math.round((p.durationSeconds - p.positionSeconds) / 60));
    return minutes >= 60 ? `Reste ${Math.floor(minutes / 60)} h ${String(minutes % 60).padStart(2, '0')}` : `Reste ${minutes} min`;
  }
}
