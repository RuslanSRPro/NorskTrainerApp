import { register } from 'node:module';
import { pathToFileURL } from 'node:url';
globalThis.Deno ??= { env: { get: () => undefined }, serve: () => {} };
register('./deno-stubs-loader.mjs', pathToFileURL(import.meta.filename ?? new URL(import.meta.url).pathname));
