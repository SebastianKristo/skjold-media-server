import { useState } from 'react';
import { api } from '../../api/endpoints';
import { Icon } from '../../components/Icon';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { errorMessage } from '../../utils/hooks';

/** «Gi vurdering»: 1–5 stars or thumbs up/down. Stored as 1–10 (2 per star) via PUT /api/items/:id/rating. */
export function RatingDialog({ itemId, title, rating, onClose, onSaved }: { itemId: string; title: string; rating: number | null; onClose: () => void; onSaved: (r: number | null) => void }) {
  const notify = useToast();
  const [hover, setHover] = useState(0);
  const [busy, setBusy] = useState(false);
  const stars = rating ? Math.round(rating / 2) : 0;
  const shown = hover || stars;

  const save = async (value: number | null) => {
    setBusy(true);
    try {
      const res = await api.setRating(itemId, value);
      onSaved(res.rating);
      notify(res.rating ? 'Vurderingen er lagret' : 'Vurderingen er fjernet', 'success');
      onClose();
    } catch (e) {
      notify(errorMessage(e), 'error');
      setBusy(false);
    }
  };

  return (
    <Modal title="Gi vurdering" onClose={onClose} size="sm">
      <p className="rate__for">{title}</p>
      <div className="rate__stars" role="radiogroup" aria-label="Antall stjerner" onMouseLeave={() => setHover(0)}>
        {[1, 2, 3, 4, 5].map((n) => (
          <button
            key={n}
            role="radio"
            aria-checked={stars === n}
            aria-label={`${n} av 5 stjerner`}
            className={`rate__star ${n <= shown ? 'is-on' : ''}`}
            onMouseEnter={() => setHover(n)}
            onFocus={() => setHover(n)}
            onClick={() => save(n * 2)}
            disabled={busy}
            data-nav
          >
            <Icon name="star" size={34} filled={n <= shown} />
          </button>
        ))}
      </div>
      <div className="rate__thumbs">
        <button className={`rate__thumb ${rating != null && rating >= 8 ? 'is-on' : ''}`} onClick={() => save(10)} disabled={busy} data-nav>
          <Icon name="thumbsUp" size={22} /> Likte den
        </button>
        <button className={`rate__thumb ${rating != null && rating <= 2 ? 'is-on' : ''}`} onClick={() => save(2)} disabled={busy} data-nav>
          <Icon name="thumbsDown" size={22} /> Likte den ikke
        </button>
      </div>
      {rating != null && (
        <button className="rate__clear" onClick={() => save(null)} disabled={busy} data-nav>
          Fjern vurderingen
        </button>
      )}
    </Modal>
  );
}
