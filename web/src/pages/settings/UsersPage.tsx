// Server › Brukere og deling: accounts on the server (role, password, delete), and the people the server is shared
// with in Skjold Cloud. Household profile details (avatar, kids, PIN) live under Profiler.
import { useState } from 'react';
import { mediaUrl, request } from '../../api/client';
import { cloud, type CloudMember } from '../../api/cloud';
import { api } from '../../api/endpoints';
import type { ProfileAvatar } from '../../api/arr';
import { useAuth } from '../../auth/AuthContext';
import { useToast } from '../../components/Toast';
import { formatRelative } from '../../utils/format';
import { errorMessage } from '../../utils/hooks';
import { formatDateTime } from '../../utils/webPrefs';
import { Face } from './AccountPages';
import { AIcon, APill, Button, ButtonLink, Empty, ErrorBox, Field, fmtAgo, Loading, Page, Row, Section, Select, Sheet, TextField, Toggle, usePoll } from './ui';

interface AdminUserRow {
  id: string;
  username: string;
  displayName?: string | null;
  isAdmin: boolean;
  avatarUrl?: string | null;
  avatar?: ProfileAvatar | null;
  skjoldLinked?: boolean;
  source?: string | null;
  createdAt?: string;
  lastSeenAt?: string | null;
  isKid?: boolean;
  active?: boolean;
}

export function UsersPage() {
  const { user: me } = useAuth();
  const u = usePoll(() => request<AdminUserRow[]>('/api/users'), 0);
  const notify = useToast();
  const [adding, setAdding] = useState(false);
  const [pw, setPw] = useState<AdminUserRow | null>(null);
  const act = (p: Promise<unknown>, ok: string) => p.then(() => (notify(ok, 'success'), void u.reload()), (e) => notify(errorMessage(e), 'error'));
  return (
    <Page
      title="Brukere og deling"
      description="Hvem som har tilgang til serveren, og hva de kan gjøre."
      actions={
        <Button variant="primary" icon="plus" onClick={() => setAdding(true)}>
          Legg til bruker
        </Button>
      }
    >
      {u.error && !u.data ? (
        <ErrorBox error={u.error} onRetry={u.reload} />
      ) : !u.data ? (
        <Loading />
      ) : (
        <Section title="Brukere" description="Administratorer kan endre innstillinger, biblioteker og brukere." aside={`${u.data.length}`}>
          {u.data.map((x) => (
            <div key={x.id} className="arow arow--media">
              <Face name={x.displayName || x.username} avatar={x.avatar} src={x.avatarUrl} size={40} ring={x.skjoldLinked || x.source === 'skjold'} ringTitle="Koblet til en Skjold-konto" />
              <div className="arow__text">
                <div className="arow__label">
                  {x.displayName || x.username} {x.id === me?.id && <span className="a-faint">(deg)</span>}
                  {x.skjoldLinked && (
                    <APill tone="gold">
                      <AIcon name="shield" size={11} /> Skjold
                    </APill>
                  )}
                  {x.active === false && <APill tone="red">Deaktivert</APill>}
                </div>
                <div className="arow__help">
                  <span className="mono">{x.username}</span> · sist sett {x.lastSeenAt ? fmtAgo(x.lastSeenAt) : 'aldri'}
                  {x.createdAt ? ` · opprettet ${formatDateTime(x.createdAt)}` : ''}
                </div>
              </div>
              <div className="arow__control">
                {x.isKid ? (
                  <APill tone="green">Barneprofil</APill>
                ) : (
                  <Select
                    label={`Rolle for ${x.username}`}
                    disabled={x.id === me?.id}
                    value={x.isAdmin ? 'admin' : 'user'}
                    onChange={(v) => act(request(`/api/users/${encodeURIComponent(x.id)}`, { method: 'PATCH', body: { isAdmin: v === 'admin' } }), v === 'admin' ? 'Er nå administrator' : 'Er ikke lenger administrator')}
                    options={[
                      { value: 'admin', label: 'Administrator' },
                      { value: 'user', label: 'Bruker' },
                    ]}
                  />
                )}
                <Button size="sm" variant="ghost" onClick={() => setPw(x)}>
                  Nytt passord
                </Button>
                {x.id !== me?.id && (
                  <Button size="sm" variant="ghost" iconOnly icon="trash" aria-label={`Slett ${x.username}`} onClick={() => window.confirm(`Slette brukeren «${x.username}»? Historikken slettes også.`) && act(api.deleteUser(x.id), 'Brukeren er slettet')} />
                )}
              </div>
            </div>
          ))}
        </Section>
      )}
      <CloudMembersSection />
      {adding && <NewUserSheet onClose={() => setAdding(false)} onDone={() => (setAdding(false), void u.reload())} />}
      {pw && <PasswordSheet user={pw} onClose={() => setPw(null)} />}
    </Page>
  );
}

function CloudMembersSection() {
  const notify = useToast();
  const status = usePoll(() => cloud.status(), 0);
  const paired = !!status.data?.paired;
  const m = usePoll(() => (paired ? cloud.members() : Promise.resolve(null)), 0, [paired]);
  const [busy, setBusy] = useState(false);
  const syncNow = async () => {
    setBusy(true);
    try {
      m.setData(await cloud.syncMembers());
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  const label = (x: CloudMember) => x.name || x.email || x.username || x.sub;
  if (!status.data) return null;
  if (!paired)
    return (
      <Section title="Deling med Skjold Cloud">
        <Row label="Del serveren med familie og venner" help="Koble serveren til Skjold Cloud. Personer du deler med, får en bruker her automatisk.">
          <ButtonLink to="/settings/server/fjerntilgang">Koble til Skjold Cloud</ButtonLink>
        </Row>
      </Section>
    );
  return (
    <Section
      title="Deling med Skjold Cloud"
      description={
        <>
          Del serveren på{' '}
          <a className="a-link" href="https://hjem.skjold-lab.com/cloud" target="_blank" rel="noreferrer">
            hjem.skjold-lab.com/cloud
          </a>
          , så får personene en bruker her automatisk. Fjernes de der, deaktiveres brukeren her.
        </>
      }
      aside={
        <Button size="sm" icon="refresh" onClick={() => void syncNow()} disabled={busy}>
          {busy ? 'Oppdaterer …' : 'Oppdater'}
        </Button>
      }
    >
      {m.error && !m.data ? (
        <Empty title="Kunne ikke hente medlemmene">{errorMessage(m.error)}</Empty>
      ) : !m.data ? (
        <Loading />
      ) : (
        <>
          {m.data.error && <Row label="Feil fra Skjold Cloud" help={<span className="a-error">{m.data.error}</span>} />}
          {m.data.members.length === 0 ? (
            <Empty title={m.data.syncedAt ? 'Ingen er delt med serveren ennå' : 'Medlemslisten er ikke tilgjengelig ennå'} />
          ) : (
            m.data.members.map((x) => (
              <div key={x.sub} className={`arow arow--media ${x.active ? '' : 'is-disabled'}`}>
                <Face name={label(x)} src={mediaUrl(x.avatarUrl)} size={36} />
                <div className="arow__text">
                  <div className="arow__label">
                    {label(x)} {!x.active && <APill>Deaktivert</APill>}
                  </div>
                  <div className="arow__help">{[x.email, x.username ? `bruker ${x.username}` : null, x.addedAt ? `lagt til ${formatRelative(x.addedAt)}` : null].filter(Boolean).join(' · ')}</div>
                </div>
                <div className="arow__control">
                  <APill tone={x.role === 'owner' ? 'gold' : undefined}>{x.role === 'owner' ? 'Eier' : x.role === 'admin' ? 'Administrator' : 'Medlem'}</APill>
                  {x.isAdmin && x.role === 'member' && <APill>Admin her</APill>}
                </div>
              </div>
            ))
          )}
          {m.data.syncedAt && <Row label="Sist synkronisert" help={formatRelative(m.data.syncedAt) ?? undefined} />}
        </>
      )}
    </Section>
  );
}

function NewUserSheet({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const [f, setF] = useState({ username: '', password: '', isAdmin: false });
  const [busy, setBusy] = useState(false);
  const notify = useToast();
  const ok = !!f.username.trim() && f.password.length >= 4;
  const save = async () => {
    setBusy(true);
    try {
      await api.createUser({ ...f, username: f.username.trim() });
      notify(`Brukeren «${f.username.trim()}» er opprettet`, 'success');
      onDone();
    } catch (e) {
      notify(errorMessage(e), 'error');
    } finally {
      setBusy(false);
    }
  };
  return (
    <Sheet
      title="Legg til bruker"
      onClose={onClose}
      footer={
        <>
          <Button onClick={onClose}>Avbryt</Button>
          <Button variant="primary" disabled={busy || !ok} onClick={() => void save()}>
            Opprett
          </Button>
        </>
      }
    >
      <Field label="Brukernavn">
        <TextField wide label="Brukernavn" value={f.username} onChange={(v) => setF({ ...f, username: v })} autoFocus />
      </Field>
      <Field label="Passord" hint="Minst 4 tegn.">
        <TextField wide secret label="Passord" value={f.password} onChange={(v) => setF({ ...f, password: v })} onEnter={() => ok && void save()} />
      </Field>
      <div className="agroup">
        <Row label="Administrator" help="Kan endre innstillinger, biblioteker og brukere.">
          <Toggle checked={f.isAdmin} onChange={(v) => setF({ ...f, isAdmin: v })} label="Administrator" />
        </Row>
      </div>
    </Sheet>
  );
}

function PasswordSheet({ user, onClose }: { user: AdminUserRow; onClose: () => void }) {
  const [pw, setPw] = useState('');
  const notify = useToast();
  const save = () =>
    request(`/api/users/${encodeURIComponent(user.id)}`, { method: 'PATCH', body: { password: pw } }).then(
      () => (notify('Passordet er endret – andre enheter er logget ut', 'success'), onClose()),
      (e) => notify(errorMessage(e), 'error'),
    );
  return (
    <Sheet
      title={`Nytt passord for ${user.displayName || user.username}`}
      onClose={onClose}
      footer={
        <>
          <Button onClick={onClose}>Avbryt</Button>
          <Button variant="primary" disabled={pw.length < 4} onClick={() => void save()}>
            Lagre
          </Button>
        </>
      }
    >
      <Field label="Nytt passord" hint="Minst 4 tegn. Brukeren logges ut på alle andre enheter.">
        <TextField wide secret label="Nytt passord" value={pw} onChange={setPw} autoFocus onEnter={() => pw.length >= 4 && void save()} />
      </Field>
    </Sheet>
  );
}
