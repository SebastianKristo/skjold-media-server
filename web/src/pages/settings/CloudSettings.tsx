// Settings → Server → Skjold Cloud: pairing (QR + code), account, sync, remote access via a Skjold domain, and the users
// shared with this server in Skjold Cloud. Rendered inside the Server panel's <form>: every button is type="button".
import { useState } from 'react';
import { mediaUrl } from '../../api/client';
import { cloud, type CloudMember, type CloudStatus } from '../../api/cloud';
import { CloudPairPanel } from '../../components/CloudPairPanel';
import { ErrorState, Spinner } from '../../components/Feedback';
import { Icon } from '../../components/Icon';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage, useAsync } from '../../utils/hooks';
import '../../styles/cloud.css';

const CLOUD_HOME = 'https://hjem.skjold-lab.com/cloud';
/** Same rules as Skjold-hjem: 3–30 of a–z 0–9 -, no hyphen first/last, no "--". */
export const validRemoteName = (n: string) => /^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$/.test(n) && !n.includes('--');

function Switch({ checked, onChange, label, disabled }: { checked: boolean; onChange: (v: boolean) => void; label: string; disabled?: boolean }) {
  return (
    <button type="button" role="switch" aria-checked={checked} aria-label={label} className={`switch ${checked ? 'is-on' : ''}`} onClick={() => onChange(!checked)} disabled={disabled} data-nav>
      <span className="switch__knob" />
    </button>
  );
}

function Avatar({ src, name, small }: { src: string | null | undefined; name: string; small?: boolean }) {
  const [broken, setBroken] = useState(false);
  const cls = `cloud-avatar ${small ? 'cloud-avatar--sm' : ''}`;
  if (src && !broken) return <img className={cls} src={src} alt="" referrerPolicy="no-referrer" onError={() => setBroken(true)} />;
  return (
    <span className={cls} aria-hidden="true">
      {(name || '?').slice(0, 1).toUpperCase()}
    </span>
  );
}

const STATUS_TEXT = { connected: 'Tilkoblet', connecting: 'Kobler til', error: 'Feil', disabled: 'Av' } as const;

export function CloudSettings({ onChanged }: { onChanged?: () => void }) {
  const notify = useToast();
  const status = useAsync(() => cloud.status(), []);
  const [pairing, setPairing] = useState(false);
  const [busy, setBusy] = useState<null | 'sync' | 'unpair' | 'remote' | 'rename'>(null);

  if (status.error) return <ErrorState error={status.error} onRetry={status.reload} />;
  const st = status.data;

  const changed = (next?: CloudStatus) => {
    if (next) status.setData(next);
    else status.reload();
    onChanged?.();
  };

  const sync = async () => {
    setBusy('sync');
    try {
      const next = await cloud.sync();
      status.setData(next);
      if (next.lastError) notify(next.lastError, 'error');
      else notify('Synkronisert med Skjold Cloud', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  const unpair = async () => {
    if (!window.confirm('Koble serveren fra Skjold Cloud? «Logg inn med Skjold» og fjerntilgang via Skjold-domenet slås av. Brukerne beholdes.')) return;
    setBusy('unpair');
    try {
      const r = await cloud.unpair();
      notify(r.warning ? `Koblet fra lokalt. ${r.warning}` : 'Serveren er koblet fra Skjold Cloud', r.warning ? 'error' : 'success');
      changed();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(null);
    }
  };

  return (
    <div className="group glass-card form">
      <div className="settings-section__head">
        <h3 className="group__title">Skjold Cloud</h3>
        {st && <span className={`pill ${st.paired ? 'pill--accent' : ''}`}>{st.paired ? (st.lastError ? 'Må kobles til på nytt' : 'Koblet til') : 'Ikke koblet til'}</span>}
      </div>
      {!st && <Spinner size={20} />}

      {st && (!st.paired || pairing) && (
        <>
          <p className="field__hint">
            Koble serveren til Skjold-kontoen din. «Logg inn med Skjold», fjerntilgang og brukere settes da opp automatisk – du trenger ikke kopiere
            klient-ID, hemmeligheter eller adresser.
          </p>
          {pairing ? (
            <>
              <CloudPairPanel
                variant="settings"
                start={cloud.pairStart}
                poll={cloud.pairStatus}
                cancel={cloud.pairCancel}
                onApproved={(s) => {
                  setPairing(false);
                  notify(s.message ?? `Koblet til Skjold Cloud${s.account?.email ? ` som ${s.account.email}` : ''}`, s.message ? 'error' : 'success');
                  changed();
                }}
              />
              <div className="cloud-actions">
                <button type="button" className="btn btn--secondary btn--sm" onClick={() => setPairing(false)} data-nav>
                  Avbryt
                </button>
              </div>
            </>
          ) : (
            <div className="cloud-actions">
              <button type="button" className="btn btn--primary btn--sm" onClick={() => setPairing(true)} data-nav>
                Koble til Skjold Cloud
              </button>
            </div>
          )}
        </>
      )}

      {st?.paired && !pairing && (
        <>
          <div className="cloud-account">
            <Avatar src={st.account?.picture} name={st.account?.name || st.account?.email || 'S'} />
            <div>
              <div className="cloud-account__name">{st.account?.name || st.account?.email || 'Skjold-konto'}</div>
              <div className="cloud-account__sub">
                {st.account?.email ? `${st.account.email} · ` : ''}
                Sist synkronisert {formatRelative(st.lastSyncAt) ?? 'aldri'}
              </div>
            </div>
          </div>
          {st.lastError && <p className="form__error">{st.lastError}</p>}
          <div className="cloud-actions">
            {st.lastError && (
              <button type="button" className="btn btn--primary btn--sm" onClick={() => setPairing(true)} data-nav>
                Koble til på nytt
              </button>
            )}
            <button type="button" className="btn btn--secondary btn--sm" onClick={sync} disabled={!!busy} data-nav>
              {busy === 'sync' ? <Spinner size={16} /> : (
                <>
                  <Icon name="refresh" size={16} /> Synkroniser nå
                </>
              )}
            </button>
            <button type="button" className="btn btn--secondary btn--sm" onClick={unpair} disabled={!!busy} data-nav>
              {busy === 'unpair' ? <Spinner size={16} /> : 'Koble fra'}
            </button>
          </div>
          <RemoteAccess st={st} onChanged={changed} />
          <CloudMembers />
        </>
      )}
    </div>
  );
}

// ───────────── Fjerntilgang (Skjold-domene + cloudflared)

function RemoteAccess({ st, onChanged }: { st: CloudStatus; onChanged: (next?: CloudStatus) => void }) {
  const notify = useToast();
  const r = st.remote;
  const [busy, setBusy] = useState(false);
  const [renaming, setRenaming] = useState(false);
  const [name, setName] = useState('');
  const [nameError, setNameError] = useState<string | null>(null);
  const zone = r.hostname?.replace(/^media-[^.]+\./, '') ?? 'skjold-lab.com';
  const currentName = r.hostname?.match(/^media-([^.]+)\./)?.[1] ?? '';

  const put = async (enabled: boolean, newName?: string) => {
    setBusy(true);
    try {
      const next = await cloud.setRemote(enabled, newName);
      onChanged(next);
      setRenaming(false);
      notify(enabled ? (newName ? `Ny adresse: ${next.remote.url}` : 'Fjerntilgang er slått på') : 'Fjerntilgang er slått av', 'success');
      return true;
    } catch (e) {
      const msg = errorMessage(e);
      if (newName) setNameError(msg);
      else notify(msg, 'error');
      return false;
    } finally {
      setBusy(false);
    }
  };

  const rename = async () => {
    const n = name.trim().toLowerCase();
    if (!validRemoteName(n)) return setNameError('3–30 tegn: a–z, 0–9 og bindestrek (ikke først, sist eller to på rad).');
    setNameError(null);
    await put(true, n);
  };

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(r.url ?? '');
      notify('Adressen er kopiert', 'success');
    } catch {
      notify('Kunne ikke kopiere – merk og kopier manuelt', 'error');
    }
  };

  const hint = !r.available
    ? 'Ikke tilgjengelig ennå i Skjold Cloud.'
    : 'Nå serveren utenfor hjemmenettet via en sikker Skjold-adresse (Cloudflare-tunnel). Ingen ruter- eller Cloudflare-oppsett.';

  return (
    <>
      <div className="setting-row">
        <div className="setting-row__text">
          <div className="setting-row__label">Fjerntilgang</div>
          <div className="setting-row__hint">{hint}</div>
        </div>
        <div className="setting-row__control">
          {busy && !renaming ? <Spinner size={18} /> : <Switch checked={r.enabled} onChange={(v) => void put(v)} label="Fjerntilgang" disabled={busy} />}
        </div>
      </div>
      {!r.enabled && r.lastError && <p className="form__error">{r.lastError}</p>}
      {r.enabled && (
        <>
          <div className="field">
            <span className="field__label">
              <span className={`cloud-dot cloud-dot--${r.status}`} aria-hidden="true" />
              {STATUS_TEXT[r.status]}
              {r.status === 'error' && r.lastError ? ` – ${r.lastError}` : ''}
            </span>
            <div className="cloud-remote-url">
              <input className="input mono" value={r.url ?? ''} readOnly onFocus={(e) => e.currentTarget.select()} aria-label="Ekstern adresse" />
              <button type="button" className="btn btn--secondary btn--sm" onClick={copy} data-nav>
                <Icon name="copy" size={16} /> Kopier
              </button>
              {!renaming && (
                <button
                  type="button"
                  className="btn btn--secondary btn--sm"
                  onClick={() => {
                    setName(currentName);
                    setNameError(null);
                    setRenaming(true);
                  }}
                  data-nav
                >
                  Bytt adresse
                </button>
              )}
            </div>
            {r.status === 'connecting' && r.lastError && <span className="field__hint">{r.lastError}</span>}
          </div>
          {renaming && (
            <div className="field">
              <span className="field__label">Ny adresse</span>
              <div className="cloud-rename">
                <div className="cloud-rename__field">
                  <span className="cloud-rename__affix">https://media-</span>
                  <input
                    className="input mono"
                    value={name}
                    onChange={(e) => {
                      setName(e.target.value.toLowerCase());
                      setNameError(null);
                    }}
                    onKeyDown={(e) => {
                      if (e.key === 'Enter') {
                        e.preventDefault();
                        void rename();
                      }
                    }}
                    maxLength={30}
                    autoFocus
                    spellCheck={false}
                    autoComplete="off"
                    aria-label="Navn i adressen"
                  />
                  <span className="cloud-rename__affix">.{zone}</span>
                </div>
                <button type="button" className="btn btn--primary btn--sm" onClick={rename} disabled={busy} data-nav>
                  {busy ? <Spinner size={16} /> : 'Lagre'}
                </button>
                <button type="button" className="btn btn--secondary btn--sm" onClick={() => setRenaming(false)} disabled={busy} data-nav>
                  Avbryt
                </button>
              </div>
              {nameError ? <span className="form__error">{nameError}</span> : <span className="field__hint">3–30 tegn: a–z, 0–9 og bindestrek. Den gamle adressen slutter å virke.</span>}
            </div>
          )}
        </>
      )}
    </>
  );
}

// ───────────── Brukere fra Skjold Cloud

function CloudMembers() {
  const notify = useToast();
  const { data, error, reload, setData } = useAsync(() => cloud.members(), []);
  const [busy, setBusy] = useState(false);
  const syncNow = async () => {
    setBusy(true);
    try {
      setData(await cloud.syncMembers());
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  const label = (m: CloudMember) => m.name || m.email || m.username || m.sub;

  return (
    <div className="cloud-members">
      <div className="settings-section__head">
        <p className="cloud-section-title">Brukere fra Skjold Cloud</p>
        <button type="button" className="btn btn--secondary btn--sm" onClick={syncNow} disabled={busy} data-nav>
          {busy ? <Spinner size={16} /> : 'Oppdater'}
        </button>
      </div>
      <p className="field__hint">
        Personer legges til i Skjold Cloud – del serveren på{' '}
        <a href={CLOUD_HOME} target="_blank" rel="noreferrer">
          hjem.skjold-lab.com/cloud
        </a>
        , så får de en bruker her automatisk (med navn og profilbilde). Fjernes de der, deaktiveres brukeren her, men historikken beholdes.
        {data?.syncedAt ? ` Sist synkronisert ${formatRelative(data.syncedAt)}.` : ''}
      </p>
      {error && <ErrorState error={error} onRetry={reload} />}
      {data?.error && <p className="form__error">{data.error}</p>}
      {data && !data.members.length && <p className="list__sub">{data.syncedAt ? 'Ingen er delt med serveren ennå.' : 'Medlemslisten er ikke tilgjengelig ennå i Skjold Cloud.'}</p>}
      {data?.members.map((m) => (
        <div key={m.sub} className={`list__row ${m.active ? '' : 'is-inactive'}`}>
          <div className="list__icon" style={{ background: 'transparent' }}>
            <Avatar src={mediaUrl(m.avatarUrl)} name={label(m)} small />
          </div>
          <div className="list__main">
            <div className="list__title">
              {label(m)} <span className={`pill ${m.role === 'owner' ? 'pill--accent' : ''}`}>{m.role === 'owner' ? 'Eier' : m.role === 'admin' ? 'Administrator' : 'Medlem'}</span>
              {m.isAdmin && m.role === 'member' && <span className="pill">Admin her</span>}
              {!m.active && <span className="pill">Deaktivert</span>}
            </div>
            <div className="list__sub">
              {[m.email, m.username ? `bruker ${m.username}` : null, m.addedAt ? `lagt til ${formatRelative(m.addedAt)}` : null].filter(Boolean).join(' · ')}
            </div>
          </div>
        </div>
      ))}
    </div>
  );
}
