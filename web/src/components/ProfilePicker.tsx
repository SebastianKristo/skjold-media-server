// «Hvem ser på?» (docs/PROFILES.md): full-screen profile picker for household devices – round avatars, BARN badge,
// «Legg til profil» and an on-screen PIN pad. Shown at start on household devices (once per browser session) and from
// the avatar menu «Bytt profil». Switching gives this device a new token for the chosen profile, then the app reloads.
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { mediaUrl } from '../api/client';
import { ApiError } from '../api/client';
import { AVATAR_BG, AVATAR_EMOJI, MAX_RATINGS, profilesApi, type DeviceState, type Profile, type ProfileAvatar, type ProfileBody } from '../api/arr';
import { useAuth } from '../auth/AuthContext';
import { errorMessage } from '../utils/hooks';
import { Spinner } from './Feedback';
import { Icon, Wordmark } from './Icon';
import { Modal } from './Modal';
import { useToast } from './Toast';
import '../styles/profiles.css';

const PICKED_KEY = 'skjold.profilePicked';

interface ProfilesCtx {
  device: DeviceState | null;
  /** «Bytt profil» */
  openPicker: () => void;
  refreshDevice: () => void;
}
const Ctx = createContext<ProfilesCtx>({ device: null, openPicker: () => undefined, refreshDevice: () => undefined });
export const useProfiles = () => useContext(Ctx);

const sessionFlag = {
  get: () => {
    try {
      return sessionStorage.getItem(PICKED_KEY) === '1';
    } catch {
      return false;
    }
  },
  set: () => {
    try {
      sessionStorage.setItem(PICKED_KEY, '1');
    } catch {
      /* ignore */
    }
  },
};

export function ProfilesProvider({ children }: { children: ReactNode }) {
  const { status, user } = useAuth();
  const [device, setDevice] = useState<DeviceState | null>(null);
  const [open, setOpen] = useState(false);
  const refreshDevice = useCallback(() => {
    profilesApi
      .device()
      .then((d) => {
        setDevice(d);
        if (d.householdDevice && !sessionFlag.get() && !/^\/(play|auth|link)/.test(window.location.pathname)) setOpen(true);
      })
      .catch(() => setDevice(null));
  }, []);
  useEffect(() => {
    if (status === 'ready') refreshDevice();
    else setDevice(null);
  }, [status, user?.id, refreshDevice]);
  const value = useMemo(() => ({ device, openPicker: () => setOpen(true), refreshDevice }), [device, refreshDevice]);
  return (
    <Ctx.Provider value={value}>
      {children}
      {open && status === 'ready' && (
        <ProfilePicker
          onClose={() => {
            sessionFlag.set();
            setOpen(false);
          }}
        />
      )}
    </Ctx.Provider>
  );
}

/** Round avatar for a profile: picture, emoji on a colour, or the first letter. */
export function ProfileAvatarCircle({ name, avatar, avatarUrl, className = '' }: { name: string; avatar?: ProfileAvatar | null; avatarUrl?: string | null; className?: string }) {
  const [broken, setBroken] = useState(false);
  const src = mediaUrl(avatarUrl);
  const bg = avatar?.bg ?? `hsl(${[...name].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 360, 7)} 55% 62%)`;
  return (
    <span className={`pp-prof__av ${className}`} style={{ background: src && !broken ? '#222' : bg }}>
      {src && !broken ? <img src={src} alt="" onError={() => setBroken(true)} /> : avatar ? <span aria-hidden>{avatar.value}</span> : <span className="pp-initial">{name.slice(0, 1).toUpperCase()}</span>}
    </span>
  );
}

function ProfilePicker({ onClose }: { onClose: () => void }) {
  const { user, logout, completeAuth } = useAuth();
  const notify = useToast();
  const [list, setList] = useState<Profile[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [pinFor, setPinFor] = useState<Profile | null>(null);
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);

  const load = useCallback(() => {
    profilesApi.list().then(setList, (e) => setError(errorMessage(e)));
  }, []);
  useEffect(load, [load]);
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && !pinFor && !adding && onClose();
    window.addEventListener('keydown', onKey);
    document.body.classList.add('has-modal', 'has-pp');
    return () => {
      window.removeEventListener('keydown', onKey);
      document.body.classList.remove('has-modal', 'has-pp');
    };
  }, [onClose, pinFor, adding]);

  const switchTo = async (p: Profile, pin?: string) => {
    if (p.active && !pin) {
      onClose();
      return null;
    }
    setBusy(p.id);
    try {
      const res = await profilesApi.switchTo(p.id, pin);
      sessionFlag.set();
      completeAuth(res);
      // every list (home, continue watching, favourites) belongs to the profile: start fresh
      window.location.assign('/');
      return null;
    } catch (e) {
      setBusy(null);
      if (e instanceof ApiError && (e.status === 401 || e.status === 429)) return e.body as { error: string; message: string; attemptsLeft?: number; retryAfter?: number };
      notify(errorMessage(e), 'error');
      return null;
    }
  };

  const pick = (p: Profile) => {
    if (p.hasPin && !p.active) setPinFor(p);
    else void switchTo(p);
  };

  return (
    <div className="pp" role="dialog" aria-modal="true" aria-label="Hvem ser på?" data-nav-scope>
      <div className="pp__bg" aria-hidden>
        <div className="pp__glow pp__glow--indigo" />
        <div className="pp__glow pp__glow--gold" />
      </div>
      <div className="pp__top">
        <Wordmark size={22} />
        <button className="pp-close" onClick={pinFor ? () => setPinFor(null) : onClose} aria-label={pinFor ? 'Tilbake' : 'Lukk'} data-nav>
          <Icon name={pinFor ? 'arrowLeft' : 'close'} size={20} />
        </button>
      </div>
      <div className="pp__center">
        {pinFor ? (
          <PinPad profile={pinFor} onCancel={() => setPinFor(null)} onSubmit={(pin) => switchTo(pinFor, pin)} />
        ) : (
          <>
            <h1 className="pp__title">Hvem ser på?</h1>
            {error && <p style={{ color: '#ff6b61' }}>{error}</p>}
            {!list && !error && <Spinner size={36} />}
            {list && (
              <div className="pp__row">
                {list.map((p) => (
                  <button key={p.id} className={`pp-prof ${p.active ? 'is-active' : ''}`} onClick={() => pick(p)} disabled={!!busy} data-nav aria-label={`${p.name}${p.isKid ? ', barneprofil' : ''}${p.hasPin ? ', krever PIN' : ''}`}>
                    <ProfileAvatarCircle name={p.name} avatar={p.avatar} avatarUrl={p.avatarUrl} />
                    <span className="pp-prof__name">{busy === p.id ? 'Bytter …' : p.name}</span>
                    <span className="pp-prof__badges">
                      {p.isKid && <span className="pp-badge">BARN</span>}
                      {p.hasPin && (
                        <span className="pp-badge pp-badge--lock" aria-hidden>
                          <Icon name="lock" size={12} />
                        </span>
                      )}
                    </span>
                  </button>
                ))}
                {user?.isAdmin && (
                  <button className="pp-prof pp-prof--add" onClick={() => setAdding(true)} data-nav>
                    <span className="pp-prof__av">
                      <Icon name="plus" size={44} />
                    </span>
                    <span className="pp-prof__name">Legg til profil</span>
                    <span className="pp-prof__badges" />
                  </button>
                )}
              </div>
            )}
          </>
        )}
      </div>
      {!pinFor && (
        <div className="pp__foot">
          {user?.isAdmin && (
            <a className="pp-btn" href="/settings/profiler" data-nav>
              <Icon name="users" size={18} /> Administrer profiler
            </a>
          )}
          <button className="pp-btn" onClick={() => void logout()} data-nav>
            <Icon name="logout" size={18} /> Logg ut
          </button>
        </div>
      )}
      {adding && (
        <ProfileFormModal
          title="Legg til profil"
          onClose={() => setAdding(false)}
          onSave={async (body) => {
            await profilesApi.create(body);
            setAdding(false);
            load();
          }}
        />
      )}
    </div>
  );
}

/* ───────────────────────────── PIN pad */
function PinPad({ profile, onCancel, onSubmit }: { profile: Profile; onCancel: () => void; onSubmit: (pin: string) => Promise<{ error: string; message: string; attemptsLeft?: number; retryAfter?: number } | null> }) {
  const [pin, setPin] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const [shake, setShake] = useState(0);
  const [busy, setBusy] = useState(false);
  const [lockedUntil, setLockedUntil] = useState(0);
  const [, tick] = useState(0);
  useEffect(() => {
    if (!lockedUntil) return;
    const t = setInterval(() => (Date.now() > lockedUntil ? (setLockedUntil(0), setErr(null)) : tick((n) => n + 1)), 1000);
    return () => clearInterval(t);
  }, [lockedUntil]);
  const locked = lockedUntil > Date.now();

  const press = async (d: string) => {
    if (busy || locked || pin.length >= 4) return;
    const next = pin + d;
    setPin(next);
    setErr(null);
    if (next.length < 4) return;
    setBusy(true);
    const r = await onSubmit(next);
    setBusy(false);
    if (r) {
      setPin('');
      setShake((n) => n + 1);
      if (r.retryAfter) {
        setLockedUntil(Date.now() + r.retryAfter * 1000);
        setErr(r.error === 'locked' ? 'For mange feil forsøk – vent litt' : 'Feil PIN-kode – prøv igjen om ett minutt');
      } else setErr(r.attemptsLeft != null ? `Feil PIN-kode · ${r.attemptsLeft} ${r.attemptsLeft === 1 ? 'forsøk' : 'forsøk'} igjen` : r.message);
    }
  };
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (/^\d$/.test(e.key)) void press(e.key);
      else if (e.key === 'Backspace') setPin((p) => p.slice(0, -1));
      else if (e.key === 'Escape') onCancel();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });
  const secs = locked ? Math.ceil((lockedUntil - Date.now()) / 1000) : 0;

  return (
    <div className="pin">
      <ProfileAvatarCircle name={profile.name} avatar={profile.avatar} avatarUrl={profile.avatarUrl} />
      <div className="pin__title">{profile.name}</div>
      <div className="pin__sub">Skriv inn PIN-koden</div>
      <div key={shake} className={`pin__dots ${shake && err ? 'is-error' : ''}`} aria-label={`${pin.length} av 4 sifre`}>
        {[0, 1, 2, 3].map((i) => (
          <i key={i} className={i < pin.length ? 'is-on' : ''} />
        ))}
      </div>
      <div className="pin__err" role="alert">
        {err && (
          <>
            <Icon name="info" size={16} /> {err}
            {locked ? ` (${secs} s)` : ''}
          </>
        )}
      </div>
      <div className="pin__pad">
        {['1', '2', '3', '4', '5', '6', '7', '8', '9'].map((d) => (
          <button key={d} className="pin__key" onClick={() => void press(d)} disabled={busy || locked} data-nav>
            {d}
          </button>
        ))}
        <button className="pin__key pin__key--ghost" onClick={onCancel} data-nav>
          Avbryt
        </button>
        <button className="pin__key" onClick={() => void press('0')} disabled={busy || locked} data-nav>
          0
        </button>
        <button className="pin__key pin__key--ghost" onClick={() => setPin((p) => p.slice(0, -1))} aria-label="Slett siste siffer" disabled={!pin} data-nav>
          <Icon name="backspace" size={26} />
        </button>
      </div>
    </div>
  );
}

/* ───────────────────────────── add / edit profile (also used by Admin › Brukere) */
export interface ProfileFormValue {
  name: string;
  avatar: ProfileAvatar;
  isKid: boolean;
  maxRating: string;
  pin: string; // '' = unchanged (edit) / none (new)
  removePin: boolean;
  inHousehold: boolean;
}

export function ProfileFormModal({
  title,
  initial,
  hasPin,
  isAdminUser,
  onClose,
  onSave,
}: {
  title: string;
  initial?: Partial<ProfileFormValue>;
  hasPin?: boolean;
  isAdminUser?: boolean;
  onClose: () => void;
  onSave: (body: ProfileBody) => Promise<void>;
}) {
  const notify = useToast();
  const [f, setF] = useState<ProfileFormValue>({
    name: '',
    avatar: { kind: 'emoji', value: '🙂', bg: AVATAR_BG[0]! },
    isKid: false,
    maxRating: '7',
    pin: '',
    removePin: false,
    inHousehold: true,
    ...initial,
  });
  const [busy, setBusy] = useState(false);
  const pinOk = f.pin === '' || /^\d{4}$/.test(f.pin);
  const save = async () => {
    setBusy(true);
    try {
      const body: ProfileBody = { name: f.name.trim(), avatar: f.avatar, isKid: f.isKid, maxRating: f.isKid ? f.maxRating : null, inHousehold: f.inHousehold };
      if (f.pin) body.pin = f.pin;
      else if (f.removePin) body.pin = null;
      await onSave(body);
      notify('Profilen er lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Modal
      title={title}
      onClose={onClose}
      footer={
        <>
          <button className="btn btn--secondary" onClick={onClose} data-nav>
            Avbryt
          </button>
          <button className="btn btn--primary" disabled={busy || !f.name.trim() || !pinOk} onClick={() => void save()} data-nav>
            {busy ? 'Lagrer …' : 'Lagre'}
          </button>
        </>
      }
    >
      <div className="pf-preview">
        <ProfileAvatarCircle name={f.name || '?'} avatar={f.avatar} />
        <label className="pf-field" style={{ flex: 1 }}>
          <span>Navn</span>
          <input className="input" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="F.eks. Mia" maxLength={40} data-nav />
        </label>
      </div>
      <div className="pf-field">
        <span>Avatar</span>
        <div className="pf-avatars">
          {AVATAR_EMOJI.map((e) => (
            <button key={e} type="button" className={f.avatar.value === e ? 'is-on' : ''} onClick={() => setF({ ...f, avatar: { ...f.avatar, value: e } })} aria-label={`Avatar ${e}`} data-nav>
              {e}
            </button>
          ))}
        </div>
        <div className="pf-colors">
          {AVATAR_BG.map((c) => (
            <button key={c} type="button" className={f.avatar.bg === c ? 'is-on' : ''} style={{ background: c }} onClick={() => setF({ ...f, avatar: { ...f.avatar, bg: c } })} aria-label={`Farge ${c}`} data-nav />
          ))}
        </div>
      </div>
      {!isAdminUser && (
        <div className="pf-toggle">
          <div>
            <b>Barneprofil</b>
            <div className="muted" style={{ fontSize: 13 }}>Viser bare innhold innenfor aldersgrensen.</div>
          </div>
          <button type="button" role="switch" aria-checked={f.isKid} aria-label="Barneprofil" className={`switch ${f.isKid ? 'is-on' : ''}`} onClick={() => setF({ ...f, isKid: !f.isKid })} data-nav>
            <span className="switch__knob" />
          </button>
        </div>
      )}
      {f.isKid && (
        <label className="pf-field">
          <span>Aldersgrense</span>
          <select className="input" value={f.maxRating} onChange={(e) => setF({ ...f, maxRating: e.target.value })} data-nav>
            {MAX_RATINGS.map((r) => (
              <option key={r.value} value={r.value}>
                {r.label}
              </option>
            ))}
          </select>
        </label>
      )}
      <label className="pf-field">
        <span>{hasPin ? 'Ny PIN-kode (4 sifre – la stå tom for å beholde)' : 'PIN-kode (valgfritt, 4 sifre)'}</span>
        <input className={`input ${pinOk ? '' : 'is-invalid'}`} inputMode="numeric" maxLength={4} value={f.pin} onChange={(e) => setF({ ...f, pin: e.target.value.replace(/\D/g, '').slice(0, 4), removePin: false })} placeholder="••••" data-nav />
      </label>
      {hasPin && (
        <label className="pf-toggle" style={{ cursor: 'pointer' }}>
          <span>Fjern PIN-koden</span>
          <input type="checkbox" checked={f.removePin} onChange={(e) => setF({ ...f, removePin: e.target.checked, pin: '' })} />
        </label>
      )}
      <div className="pf-toggle">
        <div>
          <b>I husstanden</b>
          <div className="muted" style={{ fontSize: 13 }}>Vises i «Hvem ser på?» på delte enheter.</div>
        </div>
        <button type="button" role="switch" aria-checked={f.inHousehold} aria-label="I husstanden" className={`switch ${f.inHousehold ? 'is-on' : ''}`} onClick={() => setF({ ...f, inHousehold: !f.inHousehold })} data-nav>
          <span className="switch__knob" />
        </button>
      </div>
    </Modal>
  );
}
