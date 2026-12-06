import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// Execute the real effect body. The mock enforces FlatList's index bounds.
const source = readFileSync(new URL('../components/Lexeme360Carousel.tsx', import.meta.url), 'utf8');
const start = source.indexOf('    if (!highlightId || visibleItems.length === 0) return;');
const end = source.indexOf('\n  }, [highlightId, visibleItems', start);
assert.ok(start > 0 && end > start);
const effect = new Function('highlightId','visibleItems','setIndex','listRef',
  'requestAnimationFrame','cancelAnimationFrame','SNAP',source.slice(start,end));

function harness() {
  let count = 0;
  let nextFrame = 0;
  const frames = new Map<number, () => void>();
  const scrolls: any[] = [];
  const listRef = {current:{
    scrollToIndex(args: any) {
      if (args.index >= count) throw new Error('scrollToIndex out of range');
      scrolls.push(args);
    },
    scrollToOffset(args: any) { scrolls.push(args); },
  }};
  return {
    scrolls,
    run(ids: string[], highlight = 'target', snap = 300) {
      count = ids.length;
      return effect(highlight,ids.map(id => ({id})),() => {},listRef,
        (callback: () => void) => { const id = ++nextFrame; frames.set(id,callback); return id; },
        (id: number) => frames.delete(id),snap);
    },
    flush() {
      const pending = [...frames.values()];
      frames.clear();
      pending.forEach(callback => callback());
    },
  };
}

test('filtering the family before the animation frame does not scroll to an obsolete index', () => {
  const h = harness();
  const cleanup = h.run(['a','b','target']);
  cleanup?.();
  h.run(['a','target']);
  assert.doesNotThrow(() => h.flush());
  assert.deepEqual(h.scrolls, [{offset:300,animated:false}]);
});

test('closing the carousel cancels its pending scroll', () => {
  const h = harness();
  const cleanup = h.run(['a','target']);
  cleanup?.();
  h.flush();
  assert.deepEqual(h.scrolls, []);
});

test('opening the root itself has no target card to scroll to', () => {
  const h = harness();
  h.run(['a','b'], 'root');
  h.flush();
  assert.deepEqual(h.scrolls, []);
});
