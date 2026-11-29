import { newId, now } from './util/misc.js';

export interface Task {
  id: string;
  type: string;
  title: string;
  progress: number;
  status: 'queued' | 'running' | 'done' | 'failed';
  startedAt: string | null;
  finishedAt: string | null;
  error: string | null;
}

const tasks = new Map<string, Task>();
const queues = new Map<string, Promise<void>>();
const dedupe = new Map<string, string>(); // key -> task id (queued/running)

export type Progress = (p: number, title?: string) => void;

// Queues with a concurrency limit (e.g. «downloads» = Maks samtidige bakgrunnstranskodinger); others run one at a time.
const limits = new Map<string, () => number>();
const active = new Map<string, number>();
const waiters = new Map<string, (() => void)[]>();
export function setQueueConcurrency(queue: string, fn: () => number) {
  limits.set(queue, fn);
}
async function acquire(queue: string) {
  const max = Math.max(1, limits.get(queue)!());
  if ((active.get(queue) ?? 0) < max) {
    active.set(queue, (active.get(queue) ?? 0) + 1);
    return;
  }
  await new Promise<void>((r) => waiters.set(queue, [...(waiters.get(queue) ?? []), r]));
  active.set(queue, (active.get(queue) ?? 0) + 1);
}
function release(queue: string) {
  active.set(queue, Math.max(0, (active.get(queue) ?? 1) - 1));
  const max = Math.max(1, limits.get(queue)!());
  const w = waiters.get(queue) ?? [];
  // Wake as many waiters as there are free slots (the limit may have been raised meanwhile)
  let free = max - (active.get(queue) ?? 0);
  while (w.length && free-- > 0) w.shift()!();
}

type FailListener = (task: Task, error: unknown) => void;
const failListeners = new Set<FailListener>();
/** Called when a task fails (Varsler). */
export function onTaskFailed(fn: FailListener) {
  failListeners.add(fn);
}

/**
 * Enqueue a background task. Tasks in the same queue run one at a time.
 * `key` dedupes identical queued/running tasks (e.g. scanning the same library twice).
 */
export function enqueue(
  queue: string,
  type: string,
  title: string,
  fn: (progress: Progress) => Promise<void>,
  key?: string,
): Task {
  if (key) {
    const existing = dedupe.get(key);
    if (existing) {
      const t = tasks.get(existing);
      if (t && (t.status === 'queued' || t.status === 'running')) return t;
    }
  }
  const task: Task = { id: newId(), type, title, progress: 0, status: 'queued', startedAt: null, finishedAt: null, error: null };
  tasks.set(task.id, task);
  if (key) dedupe.set(key, task.id);
  const body = async () => {
    task.status = 'running';
    task.startedAt = now();
    try {
      await fn((p, t) => {
        task.progress = Math.max(0, Math.min(1, p));
        if (t) task.title = t;
      });
      task.status = 'done';
      task.progress = 1;
    } catch (e: any) {
      task.status = 'failed';
      task.error = String(e?.message ?? e);
      console.error(`[task] ${type} failed:`, e);
      for (const fn of failListeners) {
        try {
          fn(task, e);
        } catch {
          /* ignore */
        }
      }
    } finally {
      task.finishedAt = now();
      if (key && dedupe.get(key) === task.id) dedupe.delete(key);
      prune();
    }
  };
  if (limits.has(queue)) {
    void (async () => {
      await acquire(queue);
      try {
        await body();
      } finally {
        release(queue);
      }
    })();
    return task;
  }
  const prev = queues.get(queue) ?? Promise.resolve();
  const next = prev.then(body);
  queues.set(queue, next);
  return task;
}

function prune() {
  const finished = [...tasks.values()].filter((t) => t.status === 'done' || t.status === 'failed');
  if (finished.length > 50) {
    finished
      .sort((a, b) => (a.finishedAt ?? '').localeCompare(b.finishedAt ?? ''))
      .slice(0, finished.length - 50)
      .forEach((t) => tasks.delete(t.id));
  }
}

export function listTasks(): Task[] {
  return [...tasks.values()].sort((a, b) => {
    const rank = (t: Task) => (t.status === 'running' ? 0 : t.status === 'queued' ? 1 : 2);
    return rank(a) - rank(b) || (b.startedAt ?? '').localeCompare(a.startedAt ?? '');
  });
}
