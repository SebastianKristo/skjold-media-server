// Medie-motor (Jellyfin) and plugins – docs/API.md «Medie-motor og plugins». Admin only.
import { request } from './client';

const id = encodeURIComponent;

export interface EngineStatus {
  mode: 'builtin' | 'jellyfin';
  running: boolean;
  ready: boolean;
  starting: boolean;
  version: string | null;
  url: string | null;
  managed: boolean;
  managedAvailable: boolean;
  managedPid: number | null;
  externalUrl: string | null;
  hasExternalApiKey: boolean;
  serverName: string | null;
  restartRequired: boolean;
  error: string | null;
  startedAt: string | null;
  migratedAt: string | null;
  hasBuiltinLibraries: boolean;
}

export interface EngineConfig {
  mode?: 'builtin' | 'jellyfin';
  managed?: boolean;
  url?: string;
  apiKey?: string;
}

export interface InstalledPlugin {
  id: string;
  name: string;
  version: string;
  description: string;
  status: string; // active | restart | disabled | malfunctioned | notSupported | superseded | deleted
  canUninstall: boolean;
  hasConfiguration: boolean;
  imageUrl: string | null;
}

export interface CatalogVersion {
  version: string;
  targetAbi: string | null;
  repositoryUrl: string;
  repositoryName: string | null;
  changelog: string | null;
  timestamp: string | null;
}

export interface CatalogPlugin {
  guid: string;
  name: string;
  category: string;
  description: string;
  overview: string;
  owner: string | null;
  imageUrl: string | null;
  installed: boolean;
  installedVersion: string | null;
  versions: CatalogVersion[];
}

export interface PluginRepository {
  name: string;
  url: string;
  enabled: boolean;
}

export const engineApi = {
  status: () => request<EngineStatus>('/api/engine/status'),
  configure: (body: EngineConfig) => request<EngineStatus>('/api/engine/configure', { method: 'POST', body }),
  test: (url: string, apiKey?: string) =>
    request<{ ok: boolean; version?: string; serverName?: string; error?: string }>('/api/engine/test', { method: 'POST', body: { url, apiKey } }),
  restart: () => request<EngineStatus>('/api/engine/restart', { method: 'POST' }),
  migrate: (body: { libraries?: boolean; watchState?: boolean } = {}) =>
    request<{ taskId: string }>('/api/engine/migrate', { method: 'POST', body }),
  log: () => request<{ lines: string[]; ffmpeg: { file: string; modified: string; lines: string[]; errors: string[] } | null }>('/api/engine/log'),

  plugins: () => request<InstalledPlugin[]>('/api/plugins'),
  catalog: () => request<CatalogPlugin[]>('/api/plugins/catalog'),
  install: (p: { guid: string; name: string; version?: string; repositoryUrl?: string }) =>
    request<{ ok: true }>('/api/plugins/install', { method: 'POST', body: p }),
  setEnabled: (p: InstalledPlugin, enabled: boolean) =>
    request<{ ok: true }>(`/api/plugins/${id(p.id)}/${id(p.version)}/${enabled ? 'enable' : 'disable'}`, { method: 'POST' }),
  uninstall: (p: InstalledPlugin) => request<{ ok: true }>(`/api/plugins/${id(p.id)}/${id(p.version)}`, { method: 'DELETE' }),
  configuration: (pluginId: string) => request<Record<string, unknown>>(`/api/plugins/${id(pluginId)}/configuration`),
  saveConfiguration: (pluginId: string, config: unknown) =>
    request<Record<string, unknown>>(`/api/plugins/${id(pluginId)}/configuration`, { method: 'PUT', body: config }),
  repositories: () => request<PluginRepository[]>('/api/plugins/repositories'),
  saveRepositories: (list: PluginRepository[]) => request<PluginRepository[]>('/api/plugins/repositories', { method: 'PUT', body: list }),
  suggestedRepositories: () => request<{ name: string; url: string; description: string }[]>('/api/plugins/repositories/suggested'),
};
