// «<brukernavn>»: Konto (navn, profilbilde, passord, Skjold-konto), Innlogging og sikkerhet (passkeys, «Koble til en enhet»,
// «Logg inn med Skjold»), Enheter (innloggede enheter + husstandsdeling) and Profiler (husstandsprofiler, barn, PIN).
import { browserSupportsWebAuthn, startRegistration } from '@simplewebauthn/browser';
import { useEffect, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { admin, type DeviceInfo } from '../../api/admin';
import { API_BASE, getToken, mediaUrl, request } from '../../api/client';
import { api } from '../../api/endpoints';
import { AVATAR_BG, AVATAR_EMOJI, MAX_RATINGS, profilesApi, type Profile, type ProfileAvatar, type ProfileBody } from '../../api/arr';
import { passkeyError, pwless, type Passkey } from '../../api/passwordless';
import { useAuth } from '../../auth/AuthContext';
import { useProfiles } from '../../components/ProfilePicker';
import { SkjoldRing } from '../../components/SkjoldRing';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import {
  AIcon, APill, Button, ButtonLink, Drawer, Empty, ErrorBox, Field, fmtAgo, Loading, Note, Page, Row, SaveBar, Section, Seg, Select, Sheet, TextField, Toggle, usePoll,
} from './ui';

/* ───────────────────────────── shared: profile face + avatar picker */
/** Round face; `ring` puts the Skjold ring around it (own Skjold session, or a user linked to a Skjold account). */
export function Face({ ring, ringTitle, ...p }: { name: string; avatar?: ProfileAvatar | null; src?: string | null; size?: number; ring?: boolean; ringTitle?: string }) {
  return (
    <SkjoldRing on={ring} size={p.size ?? 40} bg="var(--a-surface, var(--bg, #0b0b0c))" title={ringTitle}>
      <FaceInner {...p} />
    </SkjoldRing>
  );
}

function FaceInner({ name, avatar, src, size = 40 }: { name: string; avatar?: ProfileAvatar | null; src?: string | null; size?: number }) {
  const [broken, setBroken] = useState<string | null>(null);
  const url = mediaUrl(src);
  const style = { width: size, height: size, fontSize: size * 0.48 };
  if (url && broken !== url) return <img className="sface" style={style} src={url} alt="" onError={() => setBroken(url)} />;
  if (avatar?.kind === 'emoji')
    return (
      <span className="sface" style={{ ...style, background: avatar.bg }} aria-hidden>
        {avatar.value}
      </span>
    );
  return (
    <span className="sface sface--letter" style={{ ...style, fontSize: size * 0.4 }} aria-hidden>
      {(name || '?').slice(0, 1).toUpperCase()}
    </span>
  );
}

function AvatarPicker({ value, onChange }: { value: ProfileAvatar; onChange: (v: ProfileAvatar) => void }) {
  return (
    <div className="spick">
      <div className="spick__emoji" role="radiogroup" aria-label="Figur">
        {AVATAR_EMOJI.map((e) => (
          <button key={e} type="button" role="radio" aria-checked={value.value === e} className={value.value === e ? 'is-on' : ''} onClick={() => onChange({ ...value, value: e })} aria-label={`Figur ${e}`}>
            {e}
          </button>
        ))}
      </div>
      <div className="spick__colors" role="radiogroup" aria-label="Farge">
        {AVATAR_BG.map((c) => (
          <button key={c} type="button" role="radio" aria-checked={value.bg === c} className={value.bg === c ? 'is-on' : ''} style={{ background: c }} onClick={() => onChange({ ...value, bg: c })} aria-label={`Farge ${c}`} />
        ))}
      </div>
    </div>
  );
}

async function uploadAvatar(file: File) {
  const token = getToken();
  const res = await fetch(`${API_BASE}/api/me/avatar`, {
    method: 'PUT',
    headers: { 'Content-Type': file.type || 'application/octet-stream', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: file,
  });
  if (!res.ok) {
    const body = (await res.json().catch(() => null)) as { error?: string } | null;
    throw new Error(body?.error ?? 'Kunne ikke laste opp bildet');
  }
}

/* ───────────────────────────── Konto */
export function AccountPage() {
  const { user, refreshUser, logout } = useAuth();
  const notify = useToast();
  const [name, setName] = useState(user?.displayName || user?.username || '');
  const [saving, setSaving] = useState(false);
  const [picking, setPicking] = useState(false);
  const [busy, setBusy] = useState(false);
  const file = useRef<HTMLInputElement>(null);
  const baseName = user?.displayName || user?.username || '';
  useEffect(() => setName(baseName), [baseName]);
  if (!user) return null;
  const dirty = user.isAdmin && name.trim() !== baseName && name.trim() !== '';

  const saveName = async () => {
    setSaving(true);
    try {
      await profilesApi.update(user.id, { name: name.trim() });
      await refreshUser();
      notify('Endringene er lagret', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setSaving(false);
    }
  };
  const avatarAction = async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true);
    try {
      await fn();
      await refreshUser();
      notify(ok, 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };

  return (
    <Page title="Konto" description="Navnet og bildet ditt, passordet og koblingen til Skjold-kontoen.">
      <Section title="Profil">
        <Row label="Profilbilde" help="Vises i menyen, i «Hvem ser på?» og for administratoren.">
          <Face name={baseName} avatar={user.avatar} src={user.avatarUrl} size={44} ring={user.skjoldSession} ringTitle="Logget inn med Skjold" />
          <Button size="sm" icon="camera" disabled={busy} onClick={() => file.current?.click()}>
            Last opp bilde
          </Button>
          <Button size="sm" disabled={busy} onClick={() => setPicking(true)}>
            Velg figur
          </Button>
          {user.avatarUrl && (
            <Button size="sm" variant="ghost" disabled={busy} onClick={() => void avatarAction(() => request('/api/me/avatar', { method: 'DELETE' }), 'Bildet er fjernet')}>
              Fjern bilde
            </Button>
          )}
          <input
            ref={file}
            type="file"
            accept="image/png,image/jpeg,image/webp,image/gif"
            hidden
            onChange={(e) => {
              const f = e.target.files?.[0];
              e.target.value = '';
              if (f) void avatarAction(() => uploadAvatar(f), 'Profilbildet er oppdatert');
            }}
          />
        </Row>
        <Row label="Navn" help={user.isAdmin ? 'Vises i stedet for brukernavnet.' : 'Bare en administrator kan endre navnet.'}>
          {user.isAdmin ? <TextField label="Navn" value={name} onChange={setName} maxLength={40} /> : <span>{baseName}</span>}
        </Row>
        <Row label="Brukernavn" help="Brukes når du logger inn med passord.">
          <span className="mono a-muted">{user.username}</span>
        </Row>
        <Row label="Rolle">
          <APill tone={user.isAdmin ? 'gold' : undefined}>{user.isAdmin ? 'Administrator' : user.isKid ? 'Barneprofil' : 'Bruker'}</APill>
        </Row>
      </Section>

      <PasswordSection />
      <SkjoldAccountSection />

      <Section>
        <Row label="Logg ut" help="Logger ut denne nettleseren. Andre enheter logges ut under Enheter.">
          <Button variant="danger" icon="logout" onClick={() => void logout()}>
            Logg ut
          </Button>
        </Row>
      </Section>

      {picking && (
        <AvatarSheet
          initial={user.avatar ?? { kind: 'emoji', value: AVATAR_EMOJI[0]!, bg: AVATAR_BG[0]! }}
          hasPhoto={!!user.avatarUrl}
          onClose={() => setPicking(false)}
          onSave={async (avatar) => {
            await avatarAction(async () => {
              if (user.avatarUrl) await request('/api/me/avatar', { method: 'DELETE' });
              await profilesApi.update(user.id, { avatar });
            }, 'Profilbildet er oppdatert');
            setPicking(false);
          }}
        />
      )}
      <SaveBar dirty={dirty} saving={saving} onSave={() => void saveName()} onDiscard={() => (setName(baseName), notify('Endringene er forkastet', 'info'))} />
    </Page>
  );
}

function AvatarSheet({ initial, hasPhoto, onClose, onSave }: { initial: ProfileAvatar; hasPhoto: boolean; onClose: () => void; onSave: (a: ProfileAvatar) => Promise<void> }) {
  const [a, setA] = useState(initial);
  const { user } = useAuth();
  return (
    <Sheet
      title="Velg figur"
      onClose={onClose}
      footer={
        <>
          <Button onClick={onClose}>Avbryt</Button>
          <Button variant="primary" onClick={() => void onSave(a)}>
            Bruk figuren
          </Button>
        </>
      }
    >
      <div style={{ display: 'flex', justifyContent: 'center' }}>
        <Face name={user?.username ?? ''} avatar={a} size={72} />
      </div>
      <AvatarPicker value={a} onChange={setA} />
      {hasPhoto && <p className="a-muted" style={{ margin: 0, fontSize: 13 }}>Profilbildet ditt erstattes av figuren.</p>}
    </Sheet>
  );
}

function PasswordSection() {
  const { user } = useAuth();
  const notify = useToast();
  // Accounts created from a Skjold account have no password until one is chosen here.
  const [noPassword, setNoPassword] = useState(user?.hasPassword === false);
  const [f, setF] = useState({ current: '', next: '', confirm: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const submit = async () => {
    if (f.next !== f.confirm) return setError('De nye passordene er ikke like');
    if (f.next.length < 6) return setError('Passordet må ha minst 6 tegn');
    setBusy(true);
    setError(null);
    try {
      await api.changePassword(f.current, f.next);
      setF({ current: '', next: '', confirm: '' });
      notify(noPassword ? 'Passordet er lagret – du kan nå også logge inn med passord' : 'Passordet er endret', 'success');
      setNoPassword(false);
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(false);
    }
  };
  return (
    <Section title={noPassword ? 'Velg passord' : 'Passord'} description={noPassword ? 'Kontoen ble opprettet med Skjold og har ikke passord ennå.' : undefined}>
      {!noPassword && (
        <Row label="Nåværende passord">
          <TextField type="password" label="Nåværende passord" value={f.current} onChange={(v) => setF({ ...f, current: v })} />
        </Row>
      )}
      <Row label="Nytt passord" help="Minst 6 tegn.">
        <TextField type="password" label="Nytt passord" value={f.next} onChange={(v) => setF({ ...f, next: v })} invalid={!!error && f.next.length < 6} />
      </Row>
      <Row label="Gjenta nytt passord" help={error ? <span className="a-error">{error}</span> : undefined}>
        <TextField type="password" label="Gjenta nytt passord" value={f.confirm} onChange={(v) => setF({ ...f, confirm: v })} onEnter={() => void submit()} invalid={!!error && f.next !== f.confirm} />
      </Row>
      <div className="arow arow--actions">
        <Button variant="primary" disabled={busy || (!noPassword && !f.current) || !f.next || !f.confirm} onClick={() => void submit()}>
          {busy ? 'Lagrer …' : noPassword ? 'Lagre passord' : 'Endre passord'}
        </Button>
      </div>
    </Section>
  );
}

function SkjoldAccountSection() {
  const { system } = useAuth();
  const notify = useToast();
  const [params, setParams] = useSearchParams();
  const link = usePoll(() => pwless.skjoldLink(), 0);
  const [busy, setBusy] = useState(false);
  const enabled = !!system?.auth?.skjoldId?.enabled;
  const data = link.data;

  // Back from the Skjold-ID round-trip: ?linked=1 or ?error=…
  useEffect(() => {
    const linked = params.get('linked');
    const err = params.get('error');
    if (!linked && !err) return;
    if (linked) notify('Skjold-kontoen er koblet til', 'success');
    if (err) notify(err, 'error');
    const next = new URLSearchParams(params);
    next.delete('linked');
    next.delete('error');
    setParams(next, { replace: true });
    void link.reload();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!enabled && !data?.linked) return null;
  const connect = async () => {
    setBusy(true);
    try {
      const { url } = await pwless.skjoldLinkUrl('/settings/konto');
      window.location.href = url;
    } catch (e) {
      notify(errorMessage(e), 'error');
      setBusy(false);
    }
  };
  const disconnect = async () => {
    if (!window.confirm('Koble fra Skjold-kontoen? Du kan fortsatt logge inn med passord og passkeys.')) return;
    setBusy(true);
    try {
      await pwless.skjoldUnlink();
      await link.reload();
      notify('Skjold-kontoen er koblet fra', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Section title="Skjold-konto">
      <Row
        label={data?.linked ? data.name || data.email || 'Skjold-konto' : 'Ikke koblet til'}
        help={
          data?.linked
            ? `${data.email && data.name ? `${data.email} · ` : ''}koblet ${formatRelative(data.createdAt) ?? ''}. Du kan logge inn med ${system?.auth?.skjoldId?.label || '«Logg inn med Skjold»'}.`
            : 'Koble Skjold-kontoen din til denne brukeren for å logge inn med ett trykk.'
        }
      >
        {data?.linked ? (
          <Button onClick={() => void disconnect()} disabled={busy}>
            Koble fra
          </Button>
        ) : (
          <Button variant="primary" onClick={() => void connect()} disabled={busy || !enabled}>
            Koble til
          </Button>
        )}
      </Row>
    </Section>
  );
}

/* ───────────────────────────── Innlogging og sikkerhet */
export function LoginSecurityPage() {
  const { system, user } = useAuth();
  const sk = system?.auth?.skjoldId;
  return (
    <Page title="Innlogging og sikkerhet" description="Logg inn uten passord med passkeys, en kode fra en annen enhet eller Skjold-kontoen.">
      <PasskeysSection />
      <Section title="Koble til en enhet">
        <Row label="Godkjenn en kode" help="Logg inn en TV, telefon eller nettleser med koden den viser – uten å skrive passord der.">
          <ButtonLink to="/link" icon="link">
            Skriv inn kode
          </ButtonLink>
        </Row>
      </Section>
      <Section title="Logg inn med Skjold">
        <Row
          label={sk?.label || 'Logg inn med Skjold'}
          help={sk?.enabled ? 'Knappen vises på innloggingen. Kontoen din kobles under Konto.' : user?.isAdmin ? 'Kobles til automatisk når serveren er koblet til Skjold Cloud.' : 'Ikke satt opp på denne serveren.'}
        >
          <APill tone={sk?.enabled ? 'green' : undefined}>{sk?.enabled ? 'På' : 'Av'}</APill>
          {user?.isAdmin && !sk?.enabled && (
            <ButtonLink size="sm" to="/settings/server/fjerntilgang">
              Koble til Skjold Cloud
            </ButtonLink>
          )}
          {sk?.enabled && (
            <ButtonLink size="sm" to="/settings/konto">
              Til Konto
            </ButtonLink>
          )}
        </Row>
      </Section>
    </Page>
  );
}

function PasskeysSection() {
  const notify = useToast();
  const pk = usePoll(() => pwless.passkeys(), 0);
  const [name, setName] = useState('');
  const [adding, setAdding] = useState(false);
  const [busy, setBusy] = useState(false);
  const [addError, setAddError] = useState<string | null>(null);
  const supported = (() => {
    try {
      return browserSupportsWebAuthn() && window.isSecureContext;
    } catch {
      return false;
    }
  })();

  const add = async () => {
    setBusy(true);
    setAddError(null);
    try {
      const options = await pwless.passkeyRegisterOptions();
      const response = await startRegistration({ optionsJSON: options });
      const created = await pwless.passkeyRegisterVerify(response, name.trim());
      pk.setData((xs) => [...(xs ?? []), created]);
      setName('');
      setAdding(false);
      notify(`Passkey «${created.name}» er lagt til`, 'success');
    } catch (e) {
      setAddError(passkeyError(e));
    } finally {
      setBusy(false);
    }
  };
  const remove = async (p: Passkey) => {
    if (!window.confirm(`Slette passkeyen «${p.name}»? Du kan ikke lenger logge inn med den.`)) return;
    try {
      await pwless.deletePasskey(p.id);
      pk.setData((xs) => (xs ?? []).filter((x) => x.id !== p.id));
      notify('Passkeyen er slettet', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };

  return (
    <Section
      title="Passkeys"
      description="Face ID, Touch ID, Windows Hello eller en sikkerhetsnøkkel i stedet for passord."
      aside={
        supported && !adding ? (
          <Button size="sm" icon="plus" onClick={() => setAdding(true)}>
            Legg til passkey
          </Button>
        ) : undefined
      }
    >
      {!supported && (
        <div className="arow">
          <Note tone="amber">Passkeys krever HTTPS (eller localhost) og en nettleser som støtter dem.</Note>
        </div>
      )}
      {pk.error && !pk.data ? (
        <Empty title="Kunne ikke hente passkeys">{errorMessage(pk.error)}</Empty>
      ) : !pk.data ? (
        <Loading />
      ) : pk.data.length === 0 && !adding ? (
        <Row label="Ingen passkeys ennå" help="Legg til en for å logge inn med ett trykk på denne enheten." />
      ) : (
        pk.data.map((p) => (
          <Row
            key={p.id}
            label={
              <>
                <AIcon name="key" size={15} /> {p.name} {p.backedUp && <APill>Synkronisert</APill>}
              </>
            }
            help={`${p.provider ? `${p.provider} · ` : ''}lagt til ${formatRelative(p.createdAt) ?? 'nylig'} · ${p.lastUsedAt ? `sist brukt ${formatRelative(p.lastUsedAt)}` : 'aldri brukt'}`}
          >
            <Button variant="ghost" iconOnly icon="trash" aria-label={`Slett ${p.name}`} onClick={() => void remove(p)} />
          </Row>
        ))
      )}
      {adding && (
        <Row label="Navn på passkeyen" help={addError ? <span className="a-error">{addError}</span> : 'La stå tomt for å bruke navnet fra passordbehandleren.'}>
          <TextField label="Navn på passkeyen" value={name} onChange={setName} placeholder="F.eks. iPhone" maxLength={60} autoFocus onEnter={() => void add()} />
          <Button onClick={() => setAdding(false)} disabled={busy}>
            Avbryt
          </Button>
          <Button variant="primary" onClick={() => void add()} disabled={busy}>
            {busy ? 'Venter …' : 'Opprett'}
          </Button>
        </Row>
      )}
    </Section>
  );
}

/* ───────────────────────────── Enheter */
export function DevicesPage() {
  const { user } = useAuth();
  const [params, setParams] = useSearchParams();
  const all = !!user?.isAdmin && params.get('vis') === 'alle';
  const d = usePoll(() => admin.devices(all), 0, [all]);
  return (
    <Page
      title="Enheter"
      description="Enheter som er logget inn. «Logg ut» tilbakekaller tilgangen med en gang."
      actions={
        user?.isAdmin ? (
          <Seg
            label="Vis enheter"
            value={all ? 'alle' : 'mine'}
            onChange={(v) => setParams(v === 'alle' ? { vis: 'alle' } : {}, { replace: true })}
            options={[
              { value: 'mine', label: 'Mine' },
              { value: 'alle', label: 'Alle brukere' },
            ]}
          />
        ) : undefined
      }
    >
      <HouseholdDevice />
      <Section title={all ? 'Alle innloggede enheter' : 'Innloggede enheter'} aside={d.data ? `${d.data.length}` : undefined}>
        {d.error && !d.data ? <Empty title="Kunne ikke hente enhetene">{errorMessage(d.error)}</Empty> : !d.data ? <Loading /> : <DeviceRows devices={d.data} showUser={all} onChanged={d.reload} />}
      </Section>
    </Page>
  );
}

/** «Del enheten med husstanden» (docs/PROFILES.md): this browser shows «Hvem ser på?» and can switch profiles without passwords. */
function HouseholdDevice() {
  const { device, refreshDevice } = useProfiles();
  const notify = useToast();
  const [busy, setBusy] = useState(false);
  if (!device) return null;
  const toggle = async (on: boolean) => {
    setBusy(true);
    try {
      await profilesApi.setDevice(on);
      refreshDevice();
      notify(on ? 'Enheten deles nå med husstanden' : 'Enheten deles ikke lenger', 'success');
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Section title="Denne enheten">
      <Row
        label="Del enheten med husstanden"
        help="Viser «Hvem ser på?» når Skjold åpnes, så alle kan bytte til sin egen profil uten passord."
        disabledReason={device.canChange ? null : 'Bare en administrator kan dele en enhet med husstanden.'}
      >
        <Toggle checked={device.householdDevice} onChange={(v) => void toggle(v)} label="Del enheten med husstanden" disabled={busy || !device.canChange} />
      </Row>
    </Section>
  );
}

const deviceIcon = (t: string) => (/tv|appletv|androidtv/i.test(t) ? 'tv' : /ios|android|phone|mobile/i.test(t) ? 'phone' : 'monitor');

function DeviceRows({ devices, showUser, onChanged }: { devices: DeviceInfo[]; showUser?: boolean; onChanged: () => void }) {
  const notify = useToast();
  const { logout } = useAuth();
  if (!devices.length) return <Empty title="Ingen enheter" />;
  const revoke = async (x: DeviceInfo) => {
    if (!window.confirm(x.current ? 'Logge ut denne enheten (deg selv)?' : `Logge ut «${x.name}»?`)) return;
    try {
      const r = await admin.revokeDevice(x.id);
      if (r.current) return void logout();
      notify('Enheten er logget ut', 'success');
      onChanged();
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  return (
    <>
      {devices.map((x) => (
        <Row
          key={x.id}
          label={
            <>
              <AIcon name={deviceIcon(x.type)} size={16} /> {x.name} {x.current && <APill tone="gold">Denne enheten</APill>}
            </>
          }
          help={[showUser ? x.username : null, x.type, `sist brukt ${fmtAgo(x.lastSeenAt)}`, x.ip].filter(Boolean).join(' · ')}
        >
          <Button size="sm" variant="danger" onClick={() => void revoke(x)}>
            Logg ut
          </Button>
        </Row>
      ))}
    </>
  );
}

/* ───────────────────────────── Profiler */
interface UserRow {
  id: string;
  username: string;
  displayName?: string | null;
  isAdmin: boolean;
  avatarUrl?: string | null;
  avatar?: ProfileAvatar | null;
  isKid?: boolean;
  maxRating?: string | null;
  hasPin?: boolean;
  inHousehold?: boolean;
  active?: boolean;
  skjoldLinked?: boolean;
  source?: string | null;
}

export function ProfilesPage() {
  const { user } = useAuth();
  return user?.isAdmin ? <AdminProfiles /> : <MyProfile />;
}

const ratingLabel = (r?: string | null) => (r === 'A' ? 'A' : `${r ?? '7'} år`);

function AdminProfiles() {
  const { user: me, refreshUser } = useAuth();
  const u = usePoll(() => request<UserRow[]>('/api/users'), 0);
  const [edit, setEdit] = useState<UserRow | 'new' | null>(null);
  return (
    <Page
      title="Profiler"
      description="Husstandsprofiler i «Hvem ser på?». Barneprofiler ser bare innhold innenfor aldersgrensen."
      actions={
        <Button variant="primary" icon="plus" onClick={() => setEdit('new')}>
          Ny profil
        </Button>
      }
    >
      {u.error && !u.data ? (
        <ErrorBox error={u.error} onRetry={u.reload} />
      ) : !u.data ? (
        <Loading />
      ) : (
        <Section title="Profiler" aside={`${u.data.length}`}>
          {u.data.map((x) => (
            <div key={x.id} className="arow arow--media">
              <Face name={x.displayName || x.username} avatar={x.avatar} src={x.avatarUrl} size={40} ring={x.skjoldLinked || x.source === 'skjold'} ringTitle="Koblet til en Skjold-konto" />
              <div className="arow__text">
                <div className="arow__label">
                  {x.displayName || x.username} {x.id === me?.id && <span className="a-faint">(deg)</span>}
                </div>
                <div className="arow__help sbadges">
                  {x.isAdmin ? <APill tone="gold">Administrator</APill> : x.isKid ? <APill tone="green">Barn · maks {ratingLabel(x.maxRating)}</APill> : <APill>Bruker</APill>}
                  {x.hasPin && <APill>PIN</APill>}
                  {x.inHousehold === false && <APill>Ikke i husstanden</APill>}
                  {x.active === false && <APill tone="red">Deaktivert</APill>}
                </div>
              </div>
              <div className="arow__control">
                <Button size="sm" onClick={() => setEdit(x)}>
                  Rediger
                </Button>
              </div>
            </div>
          ))}
        </Section>
      )}
      {edit && (
        <ProfileDrawer
          row={edit === 'new' ? null : edit}
          onClose={() => setEdit(null)}
          onSaved={() => {
            setEdit(null);
            void u.reload();
            if (edit !== 'new' && edit.id === me?.id) void refreshUser();
          }}
        />
      )}
    </Page>
  );
}

function ProfileDrawer({ row, onClose, onSaved }: { row: UserRow | null; onClose: () => void; onSaved: () => void }) {
  const notify = useToast();
  const [f, setF] = useState({
    name: row ? row.displayName || row.username : '',
    avatar: row?.avatar ?? { kind: 'emoji' as const, value: AVATAR_EMOJI[0]!, bg: AVATAR_BG[0]! },
    isKid: !!row?.isKid,
    maxRating: row?.maxRating ?? '7',
    pin: '',
    removePin: false,
    inHousehold: row ? row.inHousehold !== false : true,
  });
  const [busy, setBusy] = useState(false);
  const pinOk = f.pin === '' || /^\d{4}$/.test(f.pin);
  const save = async () => {
    setBusy(true);
    try {
      const body: ProfileBody = { name: f.name.trim(), avatar: f.avatar, inHousehold: f.inHousehold };
      if (!row?.isAdmin) {
        body.isKid = f.isKid;
        body.maxRating = f.isKid ? f.maxRating : null;
      }
      if (f.pin) body.pin = f.pin;
      else if (f.removePin) body.pin = null;
      if (row) await profilesApi.update(row.id, body);
      else await profilesApi.create(body);
      notify(row ? 'Profilen er lagret' : `Profilen «${f.name.trim()}» er opprettet`, 'success');
      onSaved();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Drawer
      title={row ? `Profil: ${row.displayName || row.username}` : 'Ny profil'}
      onClose={onClose}
      footer={
        <>
          <Button onClick={onClose}>Avbryt</Button>
          <Button variant="primary" disabled={busy || !f.name.trim() || !pinOk} onClick={() => void save()}>
            {busy ? 'Lagrer …' : 'Lagre'}
          </Button>
        </>
      }
    >
      <div className="spreview">
        <Face name={f.name || '?'} avatar={f.avatar} src={row?.avatarUrl} size={64} />
        <Field label="Navn">
          <TextField label="Navn" value={f.name} onChange={(v) => setF({ ...f, name: v })} placeholder="F.eks. Mia" maxLength={40} wide />
        </Field>
      </div>
      <Field label="Figur" hint={row?.avatarUrl ? 'Profilbildet vises foran figuren.' : undefined}>
        <AvatarPicker value={f.avatar} onChange={(avatar) => setF({ ...f, avatar })} />
      </Field>
      <div className="agroup">
        {!row?.isAdmin && (
          <Row label="Barneprofil" help="Viser bare innhold innenfor aldersgrensen.">
            <Toggle checked={f.isKid} onChange={(v) => setF({ ...f, isKid: v })} label="Barneprofil" />
          </Row>
        )}
        {f.isKid && !row?.isAdmin && (
          <Row label="Aldersgrense">
            <Select label="Aldersgrense" value={f.maxRating} onChange={(v) => setF({ ...f, maxRating: v })} options={MAX_RATINGS} />
          </Row>
        )}
        <Row label="I husstanden" help="Vises i «Hvem ser på?» på delte enheter.">
          <Toggle checked={f.inHousehold} onChange={(v) => setF({ ...f, inHousehold: v })} label="I husstanden" />
        </Row>
        <Row label="PIN-kode" help={row?.hasPin ? 'Fire sifre. La stå tom for å beholde den.' : 'Valgfritt. Fire sifre som beskytter profilen.'}>
          <TextField label="PIN-kode" value={f.pin} onChange={(v) => setF({ ...f, pin: v.replace(/\D/g, '').slice(0, 4), removePin: false })} inputMode="numeric" maxLength={4} placeholder="••••" invalid={!pinOk} />
        </Row>
        {row?.hasPin && (
          <Row label="Fjern PIN-koden">
            <Toggle checked={f.removePin} onChange={(v) => setF({ ...f, removePin: v, pin: '' })} label="Fjern PIN-koden" />
          </Row>
        )}
      </div>
    </Drawer>
  );
}

function MyProfile() {
  const { user, refreshUser } = useAuth();
  const notify = useToast();
  // The household list is only available on a device shared with the household.
  const { device } = useProfiles();
  const shared = !!device?.householdDevice;
  const list = usePoll(() => (shared ? profilesApi.list() : Promise.resolve([] as Profile[])), 0, [shared]);
  const [pinOpen, setPinOpen] = useState(false);
  const [pin, setPin] = useState('');
  if (!user) return null;
  const setPinValue = async (value: string | null) => {
    try {
      await profilesApi.update(user.id, { pin: value });
      await refreshUser();
      notify(value ? 'PIN-koden er lagret' : 'PIN-koden er fjernet', 'success');
      setPinOpen(false);
      setPin('');
    } catch (e) {
      notify(errorMessage(e), 'error');
    }
  };
  return (
    <Page title="Profiler" description="Profilen din i «Hvem ser på?» og de andre i husstanden.">
      <Section title="Din profil">
        <div className="arow arow--media">
          <Face name={user.displayName || user.username} avatar={user.avatar} src={user.avatarUrl} size={40} ring={user.skjoldSession} ringTitle="Logget inn med Skjold" />
          <div className="arow__text">
            <div className="arow__label">{user.displayName || user.username}</div>
            <div className="arow__help">Bilde og navn endres under Konto.</div>
          </div>
          <div className="arow__control">
            <ButtonLink size="sm" to="/settings/konto">
              Til Konto
            </ButtonLink>
          </div>
        </div>
        <Row label="PIN-kode" help={user.hasPin ? 'Profilen er beskyttet med en PIN-kode.' : 'Fire sifre som må skrives inn når noen bytter til profilen din.'}>
          <Button size="sm" onClick={() => setPinOpen(true)}>
            {user.hasPin ? 'Endre' : 'Legg til'}
          </Button>
          {user.hasPin && (
            <Button size="sm" variant="ghost" onClick={() => void setPinValue(null)}>
              Fjern
            </Button>
          )}
        </Row>
      </Section>
      {list.data && list.data.length > 0 && (
        <Section title="Husstanden">
          {list.data.map((p: Profile) => (
            <div key={p.id} className="arow arow--media">
              <Face name={p.name} avatar={p.avatar} src={p.avatarUrl} size={36} />
              <div className="arow__text">
                <div className="arow__label">{p.name}</div>
              </div>
              <div className="arow__control sbadges">
                {p.isKid && <APill tone="green">Barn</APill>}
                {p.hasPin && <APill>PIN</APill>}
              </div>
            </div>
          ))}
        </Section>
      )}
      {pinOpen && (
        <Sheet
          title="PIN-kode"
          onClose={() => setPinOpen(false)}
          footer={
            <>
              <Button onClick={() => setPinOpen(false)}>Avbryt</Button>
              <Button variant="primary" disabled={!/^\d{4}$/.test(pin)} onClick={() => void setPinValue(pin)}>
                Lagre
              </Button>
            </>
          }
        >
          <Field label="Ny PIN-kode (fire sifre)">
            <TextField label="Ny PIN-kode" value={pin} onChange={(v) => setPin(v.replace(/\D/g, '').slice(0, 4))} inputMode="numeric" maxLength={4} placeholder="••••" autoFocus onEnter={() => /^\d{4}$/.test(pin) && void setPinValue(pin)} />
          </Field>
        </Sheet>
      )}
    </Page>
  );
}
