import { useRef, useState, type FormEvent } from 'react';
import { api } from '../api/endpoints';
import type { SubtitleSearchResult, SubtitleTrack } from '../api/types';
import { useAuth } from '../auth/AuthContext';
import { LANGUAGE_CHOICES, languageName } from '../utils/format';
import { errorMessage } from '../utils/hooks';
import { EmptyState, Spinner } from './Feedback';
import { Icon } from './Icon';
import { useToast } from './Toast';

function defaultLanguages(pref: string | null | undefined): string[] {
  const out = [pref || 'nor', 'eng'];
  return Array.from(new Set(out));
}

/** Search online subtitle providers and download a result. */
export function SubtitleSearchPanel({ itemId, onAdded }: { itemId: string; onAdded: (t: SubtitleTrack) => void }) {
  const { user } = useAuth();
  const notify = useToast();
  const [langs, setLangs] = useState<string[]>(() => defaultLanguages(user?.preferences.subtitleLanguage));
  const [results, setResults] = useState<SubtitleSearchResult[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [downloading, setDownloading] = useState<string | null>(null);

  const search = async (e?: FormEvent) => {
    e?.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const r = await api.searchSubtitles(itemId, langs);
      setResults(r.sort((a, b) => b.downloads - a.downloads));
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  };

  const download = async (r: SubtitleSearchResult) => {
    setDownloading(r.id);
    try {
      const track = await api.downloadSubtitle(itemId, r.provider, r.id);
      notify(`Undertekst lastet ned: ${languageName(track.language)}`, 'success');
      onAdded(track);
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setDownloading(null);
    }
  };

  const toggle = (code: string) => setLangs((l) => (l.includes(code) ? l.filter((x) => x !== code) : [...l, code]));

  return (
    <div className="sub-search">
      <form className="sub-search__form" onSubmit={search}>
        <div className="chips chips--wrap">
          {LANGUAGE_CHOICES.slice(0, 8).map((l) => (
            <button
              type="button"
              key={l.code}
              className={`chip chip--sm ${langs.includes(l.code) ? 'is-active' : ''}`}
              aria-pressed={langs.includes(l.code)}
              onClick={() => toggle(l.code)}
              data-nav
            >
              {l.name}
            </button>
          ))}
        </div>
        <button className="btn btn--primary btn--sm" disabled={busy || !langs.length} data-nav>
          {busy ? <Spinner size={16} /> : <Icon name="search" size={16} />} Søk
        </button>
      </form>
      {error && <p className="form__error">{error}</p>}
      {results && results.length === 0 && <EmptyState icon="subtitles" title="Fant ingen undertekster" />}
      {results && results.length > 0 && (
        <ul className="list sub-search__results">
          {results.map((r) => (
            <li key={`${r.provider}-${r.id}`} className="list__row">
              <div className="list__main">
                <div className="list__title" title={r.fileName}>
                  {r.release || r.fileName}
                </div>
                <div className="list__sub">
                  {languageName(r.language)} · {r.provider} · {r.downloads.toLocaleString('nb-NO')} nedlastinger
                  {r.rating ? ` · ★ ${r.rating.toFixed(1)}` : ''}
                  {r.hearingImpaired && ' · Hørselshemmede'}
                </div>
              </div>
              <button className="btn btn--secondary btn--sm" onClick={() => download(r)} disabled={downloading != null} data-nav>
                {downloading === r.id ? <Spinner size={16} /> : <Icon name="download" size={16} />} Hent
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/** Upload a local .srt / .vtt / .ass file as text. */
export function SubtitleUploadForm({ itemId, onAdded }: { itemId: string; onAdded: (t: SubtitleTrack) => void }) {
  const { user } = useAuth();
  const notify = useToast();
  const fileRef = useRef<HTMLInputElement>(null);
  const [file, setFile] = useState<File | null>(null);
  const [language, setLanguage] = useState(user?.preferences.subtitleLanguage || 'nor');
  const [busy, setBusy] = useState(false);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!file) return;
    if (file.size > 5_000_000) {
      notify('Filen er for stor (maks 5 MB)', 'error');
      return;
    }
    setBusy(true);
    try {
      const content = await file.text();
      const track = await api.uploadSubtitle(itemId, { fileName: file.name, language, content });
      notify('Undertekst lastet opp', 'success');
      setFile(null);
      if (fileRef.current) fileRef.current.value = '';
      onAdded(track);
    } catch (err) {
      notify(errorMessage(err), 'error');
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="sub-upload" onSubmit={submit}>
      <label className="file-input" data-nav tabIndex={0} onKeyDown={(e) => e.key === 'Enter' && fileRef.current?.click()}>
        <Icon name="upload" size={18} />
        <span>{file ? file.name : 'Velg fil (.srt, .vtt, .ass)'}</span>
        <input
          ref={fileRef}
          type="file"
          accept=".srt,.vtt,.ass,.ssa,.sub,text/vtt,application/x-subrip"
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
          hidden
        />
      </label>
      <select className="input input--sm" value={language} onChange={(e) => setLanguage(e.target.value)} aria-label="Språk">
        {LANGUAGE_CHOICES.map((l) => (
          <option key={l.code} value={l.code}>
            {l.name}
          </option>
        ))}
      </select>
      <button className="btn btn--primary btn--sm" disabled={!file || busy}>
        {busy ? <Spinner size={16} /> : 'Last opp'}
      </button>
    </form>
  );
}
