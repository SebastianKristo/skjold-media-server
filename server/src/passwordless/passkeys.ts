// Passkeys (WebAuthn) with discoverable credentials. RP ID = the hostname the client is served from.
import crypto from 'node:crypto';
import type { FastifyRequest } from 'fastify';
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type AuthenticatorTransportFuture,
  type RegistrationResponseJSON,
} from '@simplewebauthn/server';
import { all, get, json, run } from '../db.js';
import { getSettings } from '../settings.js';
import { HttpError, newId, now } from '../util/misc.js';
import { requestOrigin } from './core.js';

const CHALLENGE_TTL_MS = 5 * 60_000;

interface PasskeyRow {
  id: string;
  user_id: string;
  public_key: Uint8Array;
  counter: number;
  transports: string;
  device_type: string | null;
  backed_up: number;
  aaguid: string | null;
  name: string;
  created_at: string;
  last_used_at: string | null;
}

/** A few well-known passkey providers, used to suggest a name. */
const AAGUID_NAMES: Record<string, string> = {
  'fbfc3007-154e-4ecc-8c0b-6e020557d7bd': 'iCloud-nøkkelring',
  'dd4ec289-e01d-41c9-bb89-70fa845d4bf2': 'iCloud-nøkkelring',
  'ea9b8d66-4d01-1d21-3ce4-b6b48cb575d4': 'Google Passordlagring',
  '08987058-cadc-4b81-b6e1-30de50dcbe96': 'Windows Hello',
  '9ddd1817-af5a-4672-a2b9-3e3dd95000a9': 'Windows Hello',
  '6028b017-b1d4-4c02-b4b3-afcdafc96bb2': 'Windows Hello',
  'bada5566-a7aa-401f-bd96-45619a55120d': '1Password',
  'd548826e-79b4-db40-a3d8-11116f7e8349': 'Bitwarden',
  '531126d6-e717-415c-9320-3d9aa6981239': 'Dashlane',
  'adce0002-35bc-c60a-648b-0b25f1f05503': 'Chrome på Mac',
  '53414d53-554e-4700-0000-000000000000': 'Samsung Pass',
};

export function passkeyView(r: PasskeyRow) {
  return {
    id: r.id,
    name: r.name,
    createdAt: r.created_at,
    lastUsedAt: r.last_used_at,
    backedUp: !!r.backed_up,
    provider: (r.aaguid && AAGUID_NAMES[r.aaguid]) || null,
  };
}

/** RP ID and acceptable origins for this request. */
export function relyingParty(req: Pick<FastifyRequest, 'headers' | 'protocol'>) {
  const origin = requestOrigin(req);
  const host = new URL(origin).host;
  const rpID = new URL(origin).hostname.replace(/^\[|\]$/g, '');
  return { rpID, origins: [`https://${host}`, ...(origin.startsWith('http://') ? [origin] : [])] };
}

/** Allow http://localhost:* (dev servers behind a proxy) when the RP is localhost. */
function expectedOrigins(rpID: string, base: string[], clientDataJSON: string): string[] {
  if (rpID !== 'localhost') return base;
  try {
    const o = JSON.parse(Buffer.from(clientDataJSON, 'base64url').toString('utf8')).origin as string;
    if (/^https?:\/\/localhost(:\d+)?$/.test(o)) return [...base, o];
  } catch {
    /* fall through */
  }
  return base;
}

function storeChallenge(kind: 'register' | 'login', userId: string | null, challenge: string, rpID: string) {
  const id = newId();
  if (kind === 'register' && userId) run("DELETE FROM webauthn_challenges WHERE kind = 'register' AND user_id = ?", userId);
  run('INSERT INTO webauthn_challenges (id, kind, user_id, challenge, rp_id, expires_at) VALUES (?, ?, ?, ?, ?, ?)', id, kind, userId, challenge, rpID, Date.now() + CHALLENGE_TTL_MS);
  return id;
}

/** Fetch + delete (single use). */
function takeChallenge(where: string, ...params: string[]) {
  const row = get<{ id: string; challenge: string; rp_id: string; user_id: string | null; expires_at: number }>(`SELECT * FROM webauthn_challenges WHERE ${where}`, ...params);
  if (row) run('DELETE FROM webauthn_challenges WHERE id = ?', row.id);
  if (!row || row.expires_at < Date.now()) throw new HttpError(400, 'Forespørselen er utløpt – prøv igjen');
  return row;
}

export async function registrationOptions(req: FastifyRequest) {
  const { rpID } = relyingParty(req);
  const existing = all<PasskeyRow>('SELECT * FROM passkeys WHERE user_id = ?', req.user.id);
  const options = await generateRegistrationOptions({
    rpName: getSettings().serverName || 'Skjold',
    rpID,
    userID: new TextEncoder().encode(req.user.id),
    userName: req.user.username,
    userDisplayName: req.user.username,
    attestationType: 'none',
    excludeCredentials: existing.map((p) => ({ id: p.id, transports: json<AuthenticatorTransportFuture[]>(p.transports, []) })),
    authenticatorSelection: { residentKey: 'required', userVerification: 'preferred' },
  });
  storeChallenge('register', req.user.id, options.challenge, rpID);
  return options;
}

export async function verifyRegistration(req: FastifyRequest, body: { response?: RegistrationResponseJSON; name?: string }) {
  const response = body?.response;
  if (!response?.response?.clientDataJSON) throw new HttpError(400, 'Mangler svar fra passkey');
  const ch = takeChallenge("kind = 'register' AND user_id = ?", req.user.id);
  const { origins } = relyingParty(req);
  let verification;
  try {
    verification = await verifyRegistrationResponse({
      response,
      expectedChallenge: ch.challenge,
      expectedOrigin: expectedOrigins(ch.rp_id, origins, response.response.clientDataJSON),
      expectedRPID: ch.rp_id,
      requireUserVerification: false,
    });
  } catch (e) {
    throw new HttpError(400, `Kunne ikke registrere passkey: ${(e as Error).message}`);
  }
  if (!verification.verified) throw new HttpError(400, 'Kunne ikke bekrefte passkey');
  const info = verification.registrationInfo;
  if (get('SELECT id FROM passkeys WHERE id = ?', info.credential.id)) throw new HttpError(409, 'Denne passkeyen er allerede registrert');
  const name = (typeof body.name === 'string' && body.name.trim().slice(0, 60)) || AAGUID_NAMES[info.aaguid] || 'Passkey';
  run(
    'INSERT INTO passkeys (id, user_id, public_key, counter, transports, device_type, backed_up, aaguid, name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    info.credential.id,
    req.user.id,
    info.credential.publicKey,
    info.credential.counter,
    JSON.stringify(info.credential.transports ?? response.response.transports ?? []),
    info.credentialDeviceType,
    info.credentialBackedUp ? 1 : 0,
    info.aaguid,
    name,
    now(),
  );
  return passkeyView(get<PasskeyRow>('SELECT * FROM passkeys WHERE id = ?', info.credential.id)!);
}

export function listPasskeys(userId: string) {
  return all<PasskeyRow>('SELECT * FROM passkeys WHERE user_id = ? ORDER BY created_at', userId).map(passkeyView);
}

export function renamePasskey(userId: string, id: string, name: unknown) {
  if (typeof name !== 'string' || !name.trim()) throw new HttpError(400, 'Navn mangler');
  const r = run('UPDATE passkeys SET name = ? WHERE id = ? AND user_id = ?', name.trim().slice(0, 60), id, userId);
  if (!Number(r.changes)) throw new HttpError(404, 'Passkeyen finnes ikke');
  return passkeyView(get<PasskeyRow>('SELECT * FROM passkeys WHERE id = ?', id)!);
}

export function deletePasskey(userId: string, id: string) {
  const r = run('DELETE FROM passkeys WHERE id = ? AND user_id = ?', id, userId);
  if (!Number(r.changes)) throw new HttpError(404, 'Passkeyen finnes ikke');
  return { ok: true };
}

export async function loginOptions(req: FastifyRequest, username?: unknown) {
  const { rpID } = relyingParty(req);
  let allow: { id: string; transports: AuthenticatorTransportFuture[] }[] | undefined;
  if (typeof username === 'string' && username.trim()) {
    const u = get<{ id: string }>('SELECT id FROM users WHERE username = ?', username.trim());
    // Unknown user: fall back to a discoverable-credential prompt rather than revealing that it doesn't exist.
    if (u) {
      allow = all<PasskeyRow>('SELECT * FROM passkeys WHERE user_id = ?', u.id).map((p) => ({ id: p.id, transports: json(p.transports, []) }));
      if (!allow.length) allow = undefined;
    }
  }
  const options = await generateAuthenticationOptions({ rpID, userVerification: 'preferred', allowCredentials: allow });
  return { challengeId: storeChallenge('login', null, options.challenge, rpID), options };
}

/** Verify an assertion; returns the user id on success. */
export async function verifyLogin(req: FastifyRequest, challengeId: unknown, response: AuthenticationResponseJSON | undefined): Promise<string> {
  if (typeof challengeId !== 'string' || !response?.id || !response.response?.clientDataJSON) throw new HttpError(400, 'Ugyldig forespørsel');
  const ch = takeChallenge("id = ? AND kind = 'login'", challengeId);
  const row = get<PasskeyRow>('SELECT * FROM passkeys WHERE id = ?', response.id);
  if (!row) throw new HttpError(401, 'Passkeyen er ikke registrert på denne serveren');
  if (response.response.userHandle) {
    const handle = Buffer.from(response.response.userHandle, 'base64url').toString('utf8');
    if (handle !== row.user_id) throw new HttpError(401, 'Passkeyen hører ikke til denne brukeren');
  }
  const { origins } = relyingParty(req);
  let verification;
  try {
    verification = await verifyAuthenticationResponse({
      response,
      expectedChallenge: ch.challenge,
      expectedOrigin: expectedOrigins(ch.rp_id, origins, response.response.clientDataJSON),
      expectedRPID: ch.rp_id,
      credential: { id: row.id, publicKey: new Uint8Array(row.public_key), counter: row.counter, transports: json(row.transports, []) },
      requireUserVerification: false,
    });
  } catch (e) {
    throw new HttpError(401, `Passkey ble ikke godtatt: ${(e as Error).message}`);
  }
  if (!verification.verified) throw new HttpError(401, 'Passkey ble ikke godtatt');
  run('UPDATE passkeys SET counter = ?, last_used_at = ?, backed_up = ? WHERE id = ?', verification.authenticationInfo.newCounter, now(), verification.authenticationInfo.credentialBackedUp ? 1 : 0, row.id);
  return row.user_id;
}

export const randomPassword = () => crypto.randomBytes(32).toString('base64url');
