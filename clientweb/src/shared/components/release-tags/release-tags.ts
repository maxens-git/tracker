import { ChangeDetectionStrategy, Component, Input } from '@angular/core';
import { ReleaseInfo } from '../../services/api';

/**
 * Étiquettes compactes d'une release (1080p · HDR · HEVC · VF · WEB-DL · Pack),
 * à la place du nom brut, illisible. Les champs non reconnus sont simplement omis.
 */
@Component({
  selector: 'app-release-tags',
  standalone: true,
  template: `
    @for (tag of tags(); track tag.label) {
      <span class="tag" [class.strong]="tag.strong">{{ tag.label }}</span>
    }
  `,
  styles: `
    :host { display: inline-flex; flex-wrap: wrap; gap: 0.25rem; align-items: center; }
    .tag {
      padding: 0.1rem 0.4rem;
      border: 1px solid var(--p-content-border-color);
      border-radius: 4px;
      font-size: 0.7rem;
      font-weight: 600;
      line-height: 1.3;
      color: var(--p-text-muted-color);
      white-space: nowrap;
    }
    .tag.strong { color: var(--p-text-color); }
    :host(.dark) .tag { border-color: rgb(255 255 255 / 25%); color: rgb(255 255 255 / 70%); }
    :host(.dark) .tag.strong { color: #fff; }
  `,
  host: { '[class.dark]': 'dark' },
  changeDetection: ChangeDetectionStrategy.OnPush,
})
export class ReleaseTags {
  @Input({ required: true }) release!: ReleaseInfo;
  /** Variante pour fond noir (lecteur). */
  @Input() dark = false;

  tags(): { label: string; strong: boolean }[] {
    const r = this.release;
    const tags: { label: string; strong: boolean }[] = [];
    if (r.resolution) tags.push({ label: r.resolution, strong: true });
    if (r.hdr) tags.push({ label: 'HDR', strong: true });
    if (r.language) tags.push({ label: r.language, strong: true });
    if (r.codec) tags.push({ label: r.codec, strong: false });
    if (r.source) tags.push({ label: r.source, strong: false });
    if (r.seasonPack) tags.push({ label: 'Saison complète', strong: false });
    return tags;
  }
}
