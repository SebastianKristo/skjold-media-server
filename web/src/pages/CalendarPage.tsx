// Kalender (docs/ARR.md §2): week strip like the iPhone app (weekday, date, number of items), «Følger / Alle»,
// day sections with time pills, PREMIERE and download status dots. Library episodes + Sonarr episodes + Radarr releases.
import { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { arrApi, type ArrMovieHit, type CalendarEntry, type SearchStatus } from '../api/arr';
import { ArrSetupHint, DownloadStateLabel, MovieSheet, ShowSheet, useArr } from '../components/arr/ArrBits';
import { ErrorState, PageLoader, ProgressBar } from '../components/Feedback';
import { Icon } from '../components/Icon';
import { Img } from '../components/Img';
import { useAsync, useDocumentTitle } from '../utils/hooks';
import { readLocal, writeLocal } from '../utils/storage';
import '../styles/arr.css';

const DAY_MS = 86_400_000;
const WD = ['Man', 'Tir', 'Ons', 'Tor', 'Fre', 'Lør', 'Søn'];
const ymd = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const startOfDay = (d: Date) => new Date(d.getFullYear(), d.getMonth(), d.getDate());
const mondayOf = (d: Date) => {
  const s = startOfDay(d);
  return new Date(s.getFullYear(), s.getMonth(), s.getDate() - ((s.getDay() + 6) % 7));
};
const addDays = (d: Date, n: number) => new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);
const monthFmt = new Intl.DateTimeFormat('nb-NO', { month: 'long', year: 'numeric' });
const dayFmt = new Intl.DateTimeFormat('nb-NO', { weekday: 'long', day: 'numeric', month: 'long' });
const timeFmt = new Intl.DateTimeFormat('nb-NO', { hour: '2-digit', minute: '2-digit' });

/** "21:00" when the item has a real time (Sonarr airDateUtc), null for date-only library premieres. */
function timeOf(it: CalendarEntry): string | null {
  const iso = it.airDateUtc ?? null;
  if (!iso || !/T\d{2}:\d{2}/.test(iso) || /T00:00:00(\.0+)?Z$/.test(iso)) return null;
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? null : timeFmt.format(d);
}

const RELEASE: Record<string, string> = { cinema: 'Kinopremiere', digital: 'Digital utgivelse', physical: 'Fysisk utgivelse' };

export function CalendarPage() {
  useDocumentTitle('Kalender');
  const arr = useArr();
  const navigate = useNavigate();
  const today = startOfDay(new Date());
  const [week, setWeek] = useState(() => mondayOf(today));
  const [selected, setSelected] = useState(() => ymd(today));
  const [scope, setScope] = useState<'mine' | 'all'>(() => readLocal<'mine' | 'all'>('skjold.calendarScope', 'all'));
  const [sheet, setSheet] = useState<null | { kind: 'show'; tvdbId: number } | { kind: 'movie'; movie: ArrMovieHit }>(null);
  const days = useMemo(() => Array.from({ length: 7 }, (_, i) => addDays(week, i)), [week]);
  const from = ymd(days[0]!);
  const to = ymd(days[6]!);
  const { data, error, loading, reload } = useAsync((signal) => arrApi.calendar(from, to, scope, signal), [from, to, scope]);
  const byDay = useMemo(() => new Map((data?.days ?? []).map((d) => [d.date, d.items])), [data]);
  const secRefs = useRef(new Map<string, HTMLElement>());

  useEffect(() => writeLocal('skjold.calendarScope', scope), [scope]);
  // first load: jump to today's section (the week starts on Monday)
  const jumped = useRef(false);
  useEffect(() => {
    if (!data || jumped.current) return;
    jumped.current = true;
    const el = secRefs.current.get(ymd(today));
    if (el && el.getBoundingClientRect().top > window.innerHeight * 0.6) el.scrollIntoView({ block: 'start' });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [data]);

  const pick = (date: string) => {
    setSelected(date);
    const el = secRefs.current.get(date);
    if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };
  const shiftWeek = (n: number) => {
    const next = addDays(week, n * 7);
    setWeek(next);
    setSelected(ymd(n === 0 ? today : next));
  };

  const open = (it: CalendarEntry) => {
    const lib = it.libraryItemId ?? (it.source === 'library' || !it.source ? it.id : null);
    if (lib) return navigate(`/item/${encodeURIComponent(lib)}`);
    if (it.source === 'sonarr' && it.tvdbId && arr.sonarr) return setSheet({ kind: 'show', tvdbId: it.tvdbId });
    if (it.source === 'radarr' && it.tmdbId && arr.radarr) {
      const st: SearchStatus = it.downloadState === 'downloading' || it.downloadState === 'queued' ? 'downloading' : it.downloadState === 'available' ? 'available' : 'missing';
      setSheet({
        kind: 'movie',
        movie: {
          tmdbId: it.tmdbId, imdbId: null, title: it.title, year: it.year ?? null, overview: it.overview ?? null, runtime: null, officialRating: it.officialRating ?? null,
          posterUrl: it.posterUrl ?? null, fanartUrl: null, inCinemas: null, digitalRelease: null, status: st, libraryItemId: null, radarrId: null, requestId: null,
        },
      });
    }
  };

  const monthLabel = cap(monthFmt.format(days.find((d) => ymd(d) === selected) ?? days[0]!));
  const visible = days.filter((d) => (byDay.get(ymd(d))?.length ?? 0) > 0 || ymd(d) === selected);

  return (
    <div className="page page--padded-top cal">
      <header className="page-header">
        <h1 className="large-title">Kalender</h1>
      </header>
      <ArrSetupHint what="kommende episoder og filmer fra Sonarr og Radarr i kalenderen" />

      <section className="cal-week" aria-label="Uke">
        <div className="cal-week__head">
          <div className="cal-week__month">{monthLabel}</div>
          <span className="spacer" />
          {ymd(mondayOf(today)) !== ymd(week) && (
            <button className="cal-today-btn" onClick={() => shiftWeek(0)} data-nav>
              I dag
            </button>
          )}
        </div>
        <div className="cal-strip">
          <button className="cal-arrow" onClick={() => shiftWeek(-1)} aria-label="Forrige uke" data-nav>
            <Icon name="chevronLeft" size={20} />
          </button>
          {days.map((d, i) => {
            const key = ymd(d);
            const n = byDay.get(key)?.length ?? 0;
            return (
              <button
                key={key}
                className={`cal-day ${key === selected ? 'is-on' : ''} ${key === ymd(today) ? 'is-today' : ''}`}
                onClick={() => pick(key)}
                aria-pressed={key === selected}
                aria-label={`${cap(dayFmt.format(d))}: ${n} ${n === 1 ? 'utgivelse' : 'utgivelser'}`}
                data-nav
              >
                <small>{WD[i]}</small>
                <b>{d.getDate()}</b>
                <i className={n ? '' : 'is-zero'}>{n || '·'}</i>
              </button>
            );
          })}
          <button className="cal-arrow" onClick={() => shiftWeek(1)} aria-label="Neste uke" data-nav>
            <Icon name="chevronRight" size={20} />
          </button>
        </div>
      </section>

      <div className="cal-toolbar">
        <div className="segmented" role="tablist" aria-label="Vis">
          {(['mine', 'all'] as const).map((k) => (
            <button key={k} role="tab" aria-selected={scope === k} className={scope === k ? 'is-active' : ''} onClick={() => setScope(k)} data-nav>
              {k === 'mine' ? 'Følger' : 'Alle'}
            </button>
          ))}
        </div>
        <div className="cal-legend" aria-hidden>
          <span><i className="st-dot st-dot--available" /> I biblioteket</span>
          <span><i className="st-dot st-dot--downloading" /> Laster ned</span>
          <span><i className="st-dot st-dot--upcoming" /> Kommer</span>
          <span><i className="st-dot st-dot--missing" /> Mangler</span>
        </div>
      </div>

      {loading && !data && <PageLoader />}
      {error && <ErrorState error={error} onRetry={reload} />}
      {data &&
        visible.map((d) => {
          const key = ymd(d);
          const items = byDay.get(key) ?? [];
          const isToday = key === ymd(today);
          const rel = Math.round((startOfDay(d).getTime() - today.getTime()) / DAY_MS);
          return (
            <section
              key={key}
              className="cal-sec"
              ref={(el) => {
                if (el) secRefs.current.set(key, el);
                else secRefs.current.delete(key);
              }}
            >
              <h2 className="cal-sec__title">
                <span className={isToday ? 'is-today' : ''}>{rel === 0 ? 'I dag' : rel === 1 ? 'I morgen' : rel === -1 ? 'I går' : cap(dayFmt.format(d))}</span>
                {Math.abs(rel) <= 1 && <small>{cap(dayFmt.format(d))}</small>}
              </h2>
              {items.length === 0 ? (
                <div className="cal-empty">{scope === 'mine' ? 'Ingenting fra seriene du følger denne dagen.' : 'Ingen utgivelser denne dagen.'}</div>
              ) : (
                <div className="cal-list">
                  {items.map((it) => (
                    <CalRow key={it.id} it={it} onOpen={() => open(it)} />
                  ))}
                </div>
              )}
            </section>
          );
        })}

      {sheet?.kind === 'show' && <ShowSheet tvdbId={sheet.tvdbId} onClose={() => setSheet(null)} onChanged={reload} />}
      {sheet?.kind === 'movie' && <MovieSheet movie={sheet.movie} onClose={() => setSheet(null)} onChanged={reload} />}
    </div>
  );
}

function CalRow({ it, onOpen }: { it: CalendarEntry; onOpen: () => void }) {
  const time = timeOf(it);
  const isMovie = it.type === 'movie';
  const title = isMovie ? it.title : it.showTitle ?? it.title;
  const code = it.seasonNumber != null && it.episodeNumber != null ? `S${it.seasonNumber} · E${it.episodeNumber}` : null;
  const sub = isMovie ? [RELEASE[it.releaseKind ?? ''] ?? 'Film', it.year].filter(Boolean).join(' · ') : [code, it.title].filter(Boolean).join(' · ');
  const state = it.downloadState ?? (it.source === 'library' || !it.source ? 'available' : undefined);
  return (
    <button className="cal-row" onClick={onOpen} data-nav>
      <div className="cal-row__poster">
        <Img src={it.posterUrl ?? it.thumbUrl} title={title} width={120} showTitle={false} />
      </div>
      <div className="cal-row__main">
        <div className="cal-row__title">
          <span>{title}</span>
          {it.premiere && <span className="tag-premiere">{isMovie ? 'PREMIERE' : it.seasonNumber === 1 ? 'SERIEPREMIERE' : 'PREMIERE'}</span>}
        </div>
        <div className="cal-row__sub">{sub}</div>
        {state && <DownloadStateLabel state={state} progress={it.progress} />}
      </div>
      <div className="cal-row__right">
        {time ? <span className="time-pill">{time}</span> : <span />}
        {state === 'downloading' && it.progress != null && (
          <div className="cal-row__progress">
            <ProgressBar value={it.progress} />
          </div>
        )}
      </div>
    </button>
  );
}
