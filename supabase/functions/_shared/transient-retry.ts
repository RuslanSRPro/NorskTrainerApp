// C-1206-04 (decided 06.12.2026): a temporary database / network error during the intake is retried (3 attempts,
// 0.3 s and 1 s apart) instead of failing the whole analysis. Not retried: an error the request itself causes - SQL
// syntax / undefined object / permission 42xxx, invalid data 22xxx, constraint 23xxx, an exception raised by our own
// function P0xxx (e.g. D10_REQUEST_KEY_CONFLICT), PostgREST request errors PGRST1xx / PGRST2xx.
// The retries of one request share a time budget (withRetryBudget, AsyncLocalStorage: per request, never shared between
// requests of one isolate): a long text with many failing lookups does not wait longer and longer - when the budget is
// spent, the next error is returned at once.
import { AsyncLocalStorage } from 'node:async_hooks';

const budget = new AsyncLocalStorage<{ remainingMs: number }>();

export function withRetryBudget<T>(ms: number, fn: () => Promise<T>): Promise<T> {
  return budget.run({ remainingMs: ms }, fn);
}

export function isTransientDbError(error: any): boolean {
  const code = String(error?.code ?? '');
  if (/^(42|22|23|P0)/.test(code) || /^PGRST[12]/.test(code)) return false;
  return true;
}

function takeDelay(ms: number): boolean {
  const store = budget.getStore();
  if (!store) return true;
  if (store.remainingMs < ms) return false;
  store.remainingMs -= ms;
  return true;
}

export async function withTransientRetry<T extends { error: any }>(run: () => PromiseLike<T>,
  delays: number[] = [300, 1000]): Promise<T> {
  for (let attempt = 0; ; attempt++) {
    let result: T;
    try {
      result = await run();
    } catch (error) {
      if (attempt >= delays.length || !isTransientDbError(error) || !takeDelay(delays[attempt])) throw error;
      await new Promise((r) => setTimeout(r, delays[attempt]));
      continue;
    }
    if (!result.error || attempt >= delays.length || !isTransientDbError(result.error) || !takeDelay(delays[attempt])) {
      return result;
    }
    await new Promise((r) => setTimeout(r, delays[attempt]));
  }
}
