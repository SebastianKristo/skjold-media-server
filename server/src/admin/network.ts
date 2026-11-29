/** CIDR helpers for «Lokale nettverk» (Nettverk page): addresses in these ranges count as «hjemme» (isRemote = false). */
import net from 'node:net';

interface Cidr {
  family: 4 | 6;
  bits: bigint;
  prefix: number;
}

function toBig(ip: string): { family: 4 | 6; value: bigint } | null {
  const v4 = ip.replace(/^::ffff:/i, '');
  if (net.isIPv4(v4)) {
    const parts = v4.split('.').map(Number);
    return { family: 4, value: parts.reduce((a, p) => (a << 8n) + BigInt(p), 0n) };
  }
  if (!net.isIPv6(ip)) return null;
  let [head, tail] = ip.split('::') as [string, string | undefined];
  const h = head ? head.split(':') : [];
  const t = tail !== undefined ? (tail ? tail.split(':') : []) : [];
  const fill = tail !== undefined ? 8 - h.length - t.length : 0;
  const groups = [...h, ...Array(fill).fill('0'), ...t];
  if (groups.length !== 8) return null;
  return { family: 6, value: groups.reduce((a, g) => (a << 16n) + BigInt(parseInt(g || '0', 16)), 0n) };
}

export function parseCidrs(input: string): { cidrs: string[]; invalid: string[]; parsed: Cidr[] } {
  const cidrs: string[] = [];
  const invalid: string[] = [];
  const parsed: Cidr[] = [];
  for (const raw of input.split(/[,\s;]+/).map((s) => s.trim()).filter(Boolean)) {
    const [ip, pre] = raw.split('/');
    const b = toBig(ip ?? '');
    const max = b?.family === 4 ? 32 : 128;
    const prefix = pre === undefined ? max : Number(pre);
    if (!b || !Number.isInteger(prefix) || prefix < 0 || prefix > max) {
      invalid.push(raw);
      continue;
    }
    cidrs.push(`${ip}/${prefix}`);
    parsed.push({ family: b.family, bits: b.value, prefix });
  }
  return { cidrs, invalid, parsed };
}

let cache: { src: string; parsed: Cidr[] } | null = null;

export function ipInNetworks(ip: string, networks: string): boolean {
  if (!networks.trim()) return false;
  if (!cache || cache.src !== networks) cache = { src: networks, parsed: parseCidrs(networks).parsed };
  const b = toBig(ip);
  if (!b) return false;
  for (const c of cache.parsed) {
    if (c.family !== b.family) continue;
    const width = BigInt(c.family === 4 ? 32 : 128);
    const shift = width - BigInt(c.prefix);
    if (b.value >> shift === c.bits >> shift) return true;
  }
  return false;
}
