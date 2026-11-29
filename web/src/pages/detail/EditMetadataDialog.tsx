import { useState, type FormEvent } from 'react';
import { api } from '../../api/endpoints';
import type { ItemDetail, MetadataPatch } from '../../api/types';
import { Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';

type Field = 'title' | 'sortTitle' | 'year' | 'overview' | 'tagline' | 'genres' | 'officialRating';

export function EditMetadataDialog({ item, onClose, onDone }: { item: ItemDetail; onClose: () => void; onDone: (d: ItemDetail) => void }) {
  const notify = useToast();
  const initial = {
    title: item.title,
    sortTitle: '',
    year: item.year ? String(item.year) : '',
    overview: item.overview ?? '',
    tagline: item.tagline ?? '',
    genres: item.genres.join(', '),
    officialRating: item.officialRating ?? '',
  };
  const [form, setForm] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [locked, setLocked] = useState<string[]>(item.lockedFields);

  const set = (k: Field) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setForm({ ...form, [k]: e.target.value });

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const patch: MetadataPatch = {};
    if (form.title !== initial.title) patch.title = form.title.trim();
    if (form.sortTitle.trim()) patch.sortTitle = form.sortTitle.trim();
    if (form.year !== initial.year) {
      const y = parseInt(form.year, 10);
      patch.year = isNaN(y) ? null : y;
    }
    if (form.overview !== initial.overview) patch.overview = form.overview;
    if (form.tagline !== initial.tagline) patch.tagline = form.tagline;
    if (form.genres !== initial.genres)
      patch.genres = form.genres
        .split(',')
        .map((g) => g.trim())
        .filter(Boolean);
    if (form.officialRating !== initial.officialRating) patch.officialRating = form.officialRating.trim();
    if (!Object.keys(patch).length) {
      onClose();
      return;
    }
    setBusy(true);
    try {
      const d = await api.patchItem(item.id, patch);
      notify('Metadata lagret', 'success');
      onDone(d);
    } catch (err) {
      notify(errorMessage(err), 'error');
      setBusy(false);
    }
  };

  const unlock = async (field: string) => {
    try {
      await api.unlock(item.id, [field]);
      setLocked((l) => l.filter((f) => f !== field));
      notify('Feltet oppdateres ved neste metadata-oppdatering', 'info');
    } catch (err) {
      notify(errorMessage(err), 'error');
    }
  };

  const lockBadge = (field: string) =>
    locked.includes(field) ? (
      <button type="button" className="lock-badge" onClick={() => unlock(field)} title="Låst – klikk for å låse opp">
        Låst <Icon name="close" size={12} />
      </button>
    ) : null;

  return (
    <Modal
      title="Rediger metadata"
      onClose={onClose}
      size="lg"
      footer={
        <>
          <button className="btn btn--secondary" onClick={onClose}>
            Avbryt
          </button>
          <button className="btn btn--primary" form="meta-form" disabled={busy}>
            {busy ? <Spinner size={18} /> : 'Lagre'}
          </button>
        </>
      }
    >
      <form id="meta-form" className="form" onSubmit={submit}>
        <div className="form__row">
          <label className="field field--grow">
            <span className="field__label">Tittel {lockBadge('title')}</span>
            <input className="input" value={form.title} onChange={set('title')} required />
          </label>
          <label className="field field--year">
            <span className="field__label">År {lockBadge('year')}</span>
            <input className="input" inputMode="numeric" value={form.year} onChange={set('year')} />
          </label>
        </div>
        <div className="form__row">
          <label className="field field--grow">
            <span className="field__label">Sorteringstittel {lockBadge('sortTitle')}</span>
            <input className="input" value={form.sortTitle} onChange={set('sortTitle')} placeholder="Uendret" />
          </label>
          <label className="field field--year">
            <span className="field__label">Aldersgrense {lockBadge('officialRating')}</span>
            <input className="input" value={form.officialRating} onChange={set('officialRating')} />
          </label>
        </div>
        <label className="field">
          <span className="field__label">Slagord {lockBadge('tagline')}</span>
          <input className="input" value={form.tagline} onChange={set('tagline')} />
        </label>
        <label className="field">
          <span className="field__label">Sjangre (kommaseparert) {lockBadge('genres')}</span>
          <input className="input" value={form.genres} onChange={set('genres')} />
        </label>
        <label className="field">
          <span className="field__label">Handling {lockBadge('overview')}</span>
          <textarea className="input textarea" rows={6} value={form.overview} onChange={set('overview')} />
        </label>
        <p className="field__hint">Felt du endrer blir låst og overskrives ikke når metadata oppdateres.</p>
      </form>
    </Modal>
  );
}
