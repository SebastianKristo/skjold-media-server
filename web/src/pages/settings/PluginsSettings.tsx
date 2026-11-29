import { useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { engineApi, type CatalogPlugin, type InstalledPlugin, type PluginRepository } from '../../api/engine';
import { imageUrl } from '../../api/client';
import { EmptyState, ErrorState, PageLoader, Pill, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { Menu } from '../../components/Menu';
import { Modal } from '../../components/Modal';
import { useToast } from '../../components/Toast';
import { errorMessage, useAsync, type AsyncState } from '../../utils/hooks';
import { Toggle } from './PlaybackSettings';
import '../../styles/engine.css';

type View = 'installed' | 'catalog' | 'repos';

const STATUS: Record<string, string> = {
  active: 'Aktiv',
  restart: 'Omstart kreves',
  disabled: 'Deaktivert',
  malfunctioned: 'Feilet',
  notSupported: 'Ikke støttet',
  superseded: 'Erstattet',
  deleted: 'Avinstalleres',
};

function PluginIcon({ src, name }: { src: string | null; name: string }) {
  const [failed, setFailed] = useState(false);
  if (!src || failed) {
    return (
      <div className="plugin-icon plugin-icon--placeholder" aria-hidden>
        {name.slice(0, 1).toUpperCase()}
      </div>
    );
  }
  return <img className="plugin-icon" src={imageUrl(src) ?? undefined} alt="" loading="lazy" onError={() => setFailed(true)} />;
}

export function PluginsSettings() {
  const [, setParams] = useSearchParams();
  const status = useAsync(() => engineApi.status(), []);
  const [view, setView] = useState<View>('installed');
  const [restarting, setRestarting] = useState(false);
  const notify = useToast();
  const installed = useAsync(() => (status.data?.mode === 'jellyfin' && status.data.ready ? engineApi.plugins() : Promise.resolve([] as InstalledPlugin[])), [status.data?.mode, status.data?.ready]);

  if (status.loading && !status.data) return <PageLoader />;
  if (status.error && !status.data) return <ErrorState error={status.error} onRetry={status.reload} />;
  const s = status.data!;

  if (s.mode !== 'jellyfin') {
    return (
      <div className="settings-section">
        <h2 className="title">Plugins</h2>
        <EmptyState icon="grid" title="Plugins krever Jellyfin som motor">
          Med Jellyfin som medie-motor kan du installere Jellyfin-plugins, for eksempel Intro Skipper, ekstra metadata­kilder og undertekst­leverandører.
        </EmptyState>
        <div className="btn-row engine-center">
          <button className="btn btn--primary btn--sm" onClick={() => setParams({ tab: 'engine' }, { replace: true })} data-nav>
            Gå til Motor
          </button>
        </div>
      </div>
    );
  }

  const needsRestart = s.restartRequired || (installed.data ?? []).some((p) => p.status === 'restart' || p.status === 'deleted');

  const restart = async () => {
    setRestarting(true);
    try {
      await engineApi.restart();
      notify('Jellyfin startes på nytt – plugins lastes inn igjen', 'success');
      // wait until it is back
      for (let i = 0; i < 90; i++) {
        await new Promise((r) => setTimeout(r, 2000));
        const st = await engineApi.status().catch(() => null);
        if (st?.ready) {
          status.setData(st);
          break;
        }
      }
      installed.reload();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setRestarting(false);
    }
  };

  const changed = () => {
    installed.reload();
    engineApi.status().then(status.setData).catch(() => undefined);
  };

  return (
    <div className="settings-section">
      <div className="settings-section__head">
        <h2 className="title">Plugins</h2>
      </div>

      {needsRestart && (
        <aside className="banner engine-banner" aria-label="Omstart kreves">
          <span className="banner__icon" aria-hidden>
            <Icon name="refresh" size={22} />
          </span>
          <div className="banner__body">
            <div className="banner__title">Omstart kreves</div>
            <div className="banner__text">Installerte, fjernede eller endrede plugins tas i bruk når Jellyfin starter på nytt.</div>
          </div>
          <button className="banner__cta" onClick={restart} disabled={restarting} data-nav>
            {restarting ? <Spinner size={16} /> : 'Start Jellyfin på nytt'}
          </button>
        </aside>
      )}
      {!s.ready && <div className="form__error">Jellyfin er ikke klar{s.error ? `: ${s.error}` : ' – prøv igjen om litt'}.</div>}

      <div className="segmented" role="tablist">
        {(
          [
            ['installed', 'Installert'],
            ['catalog', 'Katalog'],
            ['repos', 'Repositorier'],
          ] as [View, string][]
        ).map(([v, label]) => (
          <button key={v} role="tab" aria-selected={view === v} className={view === v ? 'is-active' : ''} onClick={() => setView(v)} data-nav>
            {label}
          </button>
        ))}
      </div>

      {view === 'installed' && <Installed state={installed} onChanged={changed} />}
      {view === 'catalog' && <Catalog onInstalled={changed} />}
      {view === 'repos' && <Repositories />}
    </div>
  );
}

function Installed({ state, onChanged }: { state: AsyncState<InstalledPlugin[]>; onChanged: () => void }) {
  const notify = useToast();
  const [configuring, setConfiguring] = useState<InstalledPlugin | null>(null);
  const { data, error, loading, reload } = state;

  const act = async (fn: () => Promise<unknown>, msg: string) => {
    try {
      await fn();
      notify(msg, 'success');
      onChanged();
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  if (loading && !data) return <PageLoader />;
  if (error) return <ErrorState error={error} onRetry={reload} />;
  if (!data?.length) return <EmptyState icon="grid" title="Ingen plugins">Finn plugins i katalogen.</EmptyState>;

  return (
    <>
      <ul className="group glass-card list">
        {data.map((p) => (
          <li key={`${p.id}-${p.version}`} className="list__row">
            <PluginIcon src={p.imageUrl} name={p.name} />
            <div className="list__main">
              <div className="list__title">
                {p.name} <span className="muted plugin-version">{p.version}</span>
              </div>
              <div className="list__sub">
                <span className={`status plugin-status--${p.status}`}>{STATUS[p.status] ?? p.status}</span>
                {p.description && ` · ${p.description}`}
              </div>
            </div>
            <div className="list__actions">
              {p.hasConfiguration && (
                <button className="btn btn--secondary btn--sm" onClick={() => setConfiguring(p)} data-nav>
                  <Icon name="settings" size={16} /> Konfigurer
                </button>
              )}
              <Menu
                label="Flere valg"
                items={[
                  p.status === 'disabled'
                    ? { label: 'Aktiver', icon: 'check', onSelect: () => act(() => engineApi.setEnabled(p, true), `${p.name} aktiveres ved neste omstart`) }
                    : { label: 'Deaktiver', icon: 'minus', onSelect: () => act(() => engineApi.setEnabled(p, false), `${p.name} deaktiveres ved neste omstart`) },
                  ...(p.canUninstall
                    ? [
                        'separator' as const,
                        {
                          label: 'Avinstaller',
                          icon: 'trash' as const,
                          danger: true,
                          onSelect: () => {
                            if (confirm(`Avinstallere «${p.name}»?`)) void act(() => engineApi.uninstall(p), `${p.name} fjernes ved neste omstart`);
                          },
                        },
                      ]
                    : []),
                ]}
              />
            </div>
          </li>
        ))}
      </ul>
      {configuring && <ConfigDialog plugin={configuring} onClose={() => setConfiguring(null)} />}
    </>
  );
}

function ConfigDialog({ plugin, onClose }: { plugin: InstalledPlugin; onClose: () => void }) {
  const notify = useToast();
  const { data, error, reload } = useAsync(() => engineApi.configuration(plugin.id), [plugin.id]);
  const [text, setText] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const value = text ?? (data ? JSON.stringify(data, null, 2) : '');
  let parseError: string | null = null;
  try {
    if (value) JSON.parse(value);
  } catch (e) {
    parseError = (e as Error).message;
  }

  const save = async () => {
    setBusy(true);
    try {
      const saved = await engineApi.saveConfiguration(plugin.id, JSON.parse(value));
      setText(JSON.stringify(saved, null, 2));
      notify('Konfigurasjon lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal
      title={`Konfigurer ${plugin.name}`}
      onClose={onClose}
      size="lg"
      footer={
        <>
          <button className="btn btn--secondary" onClick={onClose} data-nav>
            Lukk
          </button>
          <button className="btn btn--primary" onClick={save} disabled={busy || !!parseError || !data} data-nav>
            {busy ? <Spinner size={16} /> : 'Lagre'}
          </button>
        </>
      }
    >
      {error && <ErrorState error={error} onRetry={reload} />}
      {!data && !error && <PageLoader />}
      {data && (
        <div className="form">
          <p className="field__hint">Pluginens innstillinger som JSON. Noen endringer krever omstart av Jellyfin.</p>
          <textarea className="textarea mono plugin-config" value={value} spellCheck={false} onChange={(e) => setText(e.target.value)} aria-label="Konfigurasjon (JSON)" />
          {parseError && <div className="form__error">Ugyldig JSON: {parseError}</div>}
        </div>
      )}
    </Modal>
  );
}

function Catalog({ onInstalled }: { onInstalled: () => void }) {
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => engineApi.catalog(), []);
  const [q, setQ] = useState('');
  const [category, setCategory] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [details, setDetails] = useState<CatalogPlugin | null>(null);

  const categories = useMemo(() => {
    const m = new Map<string, number>();
    for (const p of data ?? []) m.set(p.category, (m.get(p.category) ?? 0) + 1);
    return [...m.entries()].sort((a, b) => b[1] - a[1]);
  }, [data]);
  const list = useMemo(() => {
    const needle = q.trim().toLowerCase();
    return (data ?? []).filter(
      (p) => (!category || p.category === category) && (!needle || `${p.name} ${p.description} ${p.owner ?? ''}`.toLowerCase().includes(needle)),
    );
  }, [data, q, category]);

  const install = async (p: CatalogPlugin, version = p.versions[0]) => {
    setBusy(p.guid);
    try {
      await engineApi.install({ guid: p.guid, name: p.name, version: version?.version, repositoryUrl: version?.repositoryUrl });
      notify(`${p.name} installert – start Jellyfin på nytt for å ta den i bruk`, 'success');
      setData((data ?? []).map((x) => (x.guid === p.guid ? { ...x, installed: true, installedVersion: version?.version ?? null } : x)));
      onInstalled();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  if (loading && !data) return <PageLoader />;
  if (error) return <ErrorState error={error} onRetry={reload} />;

  return (
    <>
      <div className="plugin-toolbar">
        <label className="plugin-search">
          <Icon name="search" size={18} />
          <input className="input" type="search" placeholder="Søk i katalogen" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Søk i katalogen" />
        </label>
      </div>
      {categories.length > 1 && (
        <div className="chips chips--wrap plugin-chips">
          <button className={`chip chip--sm ${!category ? 'is-active' : ''}`} onClick={() => setCategory(null)} data-nav>
            Alle <span className="chip__count">{data?.length ?? 0}</span>
          </button>
          {categories.map(([c, n]) => (
            <button key={c} className={`chip chip--sm ${category === c ? 'is-active' : ''}`} onClick={() => setCategory(c)} data-nav>
              {c} <span className="chip__count">{n}</span>
            </button>
          ))}
        </div>
      )}
      {!data?.length ? (
        <EmptyState icon="grid" title="Katalogen er tom">
          Jellyfin fant ingen plugins. Sjekk at repositoriene er riktige og at serveren har internettilgang.
        </EmptyState>
      ) : !list.length ? (
        <EmptyState icon="search" title="Ingen treff">Prøv et annet søk eller en annen kategori.</EmptyState>
      ) : (
        <ul className="group glass-card list">
          {list.map((p) => (
            <li key={p.guid} className="list__row">
              <PluginIcon src={p.imageUrl} name={p.name} />
              <div className="list__main">
                <button className="list__title link-btn plugin-name" onClick={() => setDetails(p)} data-nav>
                  {p.name}
                </button>
                <div className="list__sub">
                  {p.category}
                  {p.versions[0] && ` · ${p.versions[0].version}`}
                  {p.versions[0]?.repositoryName && ` · ${p.versions[0].repositoryName}`}
                </div>
                {p.description && <div className="list__sub plugin-desc">{p.description}</div>}
              </div>
              <div className="list__actions">
                {p.installed ? (
                  <Pill>Installert {p.installedVersion ?? ''}</Pill>
                ) : (
                  <button className="btn btn--primary btn--sm" onClick={() => install(p)} disabled={!!busy || !p.versions.length} data-nav>
                    {busy === p.guid ? <Spinner size={16} /> : <><Icon name="download" size={16} /> Installer</>}
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
      {details && (
        <Modal title={details.name} onClose={() => setDetails(null)} size="md">
          <div className="form">
            <p>{details.overview || details.description}</p>
            {details.owner && <p className="muted">Utgiver: {details.owner}</p>}
            <h3 className="group__title">Versjoner</h3>
            <ul className="list">
              {details.versions.slice(0, 8).map((v) => (
                <li key={`${v.version}-${v.repositoryUrl}`} className="list__row">
                  <div className="list__main">
                    <div className="list__title">{v.version}</div>
                    <div className="list__sub">
                      {v.targetAbi && `Jellyfin ${v.targetAbi}`}
                      {v.repositoryName && ` · ${v.repositoryName}`}
                    </div>
                  </div>
                  {!details.installed && (
                    <button className="btn btn--secondary btn--sm" disabled={!!busy} onClick={() => install(details, v).then(() => setDetails(null))} data-nav>
                      Installer
                    </button>
                  )}
                </li>
              ))}
            </ul>
          </div>
        </Modal>
      )}
    </>
  );
}

function Repositories() {
  const notify = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => engineApi.repositories(), []);
  const suggested = useAsync(() => engineApi.suggestedRepositories(), []);
  const [draft, setDraft] = useState<PluginRepository[] | null>(null);
  const [busy, setBusy] = useState(false);
  const list = draft ?? data ?? [];
  const introSkipper = suggested.data?.find((r) => /intro/i.test(r.name));
  const hasIntroSkipper = list.some((r) => /intro-skipper/i.test(r.url));

  const update = (i: number, patch: Partial<PluginRepository>) => setDraft(list.map((r, j) => (j === i ? { ...r, ...patch } : r)));
  const save = async (next = list) => {
    setBusy(true);
    try {
      setData(await engineApi.saveRepositories(next.filter((r) => r.url.trim())));
      setDraft(null);
      notify('Repositorier lagret – katalogen oppdateres', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };

  if (loading && !data) return <PageLoader />;
  if (error) return <ErrorState error={error} onRetry={reload} />;

  return (
    <div className="form">
      {introSkipper && !hasIntroSkipper && (
        <aside className="banner engine-banner" aria-label="Intro Skipper">
          <span className="banner__icon" aria-hidden>
            <Icon name="skip" size={22} />
          </span>
          <div className="banner__body">
            <div className="banner__title">Intro Skipper</div>
            <div className="banner__text">Finner intro og rulletekst automatisk, så «Hopp over intro» virker på alle serier.</div>
          </div>
          <button className="banner__cta" disabled={busy} onClick={() => save([...list, { name: introSkipper.name, url: introSkipper.url, enabled: true }])} data-nav>
            Legg til Intro Skipper
          </button>
        </aside>
      )}
      <ul className="group glass-card list">
        {list.map((r, i) => (
          <li key={i} className="list__row repo-row">
            <div className="list__main repo-row__fields">
              <input className="input input--sm" value={r.name} placeholder="Navn" onChange={(e) => update(i, { name: e.target.value })} aria-label="Navn" />
              <input className="input input--sm mono" value={r.url} placeholder="https://…/manifest.json" onChange={(e) => update(i, { url: e.target.value })} aria-label="Adresse" spellCheck={false} />
            </div>
            <div className="list__actions">
              <Toggle checked={r.enabled} onChange={(v) => update(i, { enabled: v })} label={`Aktiver ${r.name}`} />
              <button className="icon-btn icon-btn--sm" aria-label={`Fjern ${r.name}`} onClick={() => setDraft(list.filter((_, j) => j !== i))} data-nav>
                <Icon name="trash" size={16} />
              </button>
            </div>
          </li>
        ))}
        {!list.length && <li className="list__row muted">Ingen repositorier.</li>}
      </ul>
      <p className="field__hint">
        Adressen til Intro Skipper er <span className="mono">https://intro-skipper.org/manifest.json</span> (fra prosjektets README – den gir riktig
        versjon for din Jellyfin). Endre den her hvis prosjektet flytter manifestet.
      </p>
      <div className="btn-row">
        <button className="btn btn--secondary btn--sm" onClick={() => setDraft([...list, { name: '', url: '', enabled: true }])} data-nav>
          <Icon name="plus" size={16} /> Legg til repositorium
        </button>
        <button className="btn btn--primary btn--sm" onClick={() => save()} disabled={busy || !draft} data-nav>
          {busy ? <Spinner size={16} /> : 'Lagre'}
        </button>
      </div>
    </div>
  );
}
