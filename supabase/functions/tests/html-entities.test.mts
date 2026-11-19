// C-1118-08: the one HTML entity decoder of the NAOB parsers (pure rules).
//   node --experimental-strip-types --test supabase/functions/tests/html-entities.test.mts
import test from 'node:test';
import assert from 'node:assert/strict';
import { decodeHtmlEntities } from '../_shared/html-entities.ts';

test('é in an expression (query 629)', () => {
  assert.equal(decodeHtmlEntities('&eacute;n fugl i h&aring;nden er bedre enn ti p&aring; taket'),
    'én fugl i hånden er bedre enn ti på taket');
  assert.equal(decodeHtmlEntities('&eacute;n etter &eacute;n'), 'én etter én');
});
test('dash, quotes, degree, thin space, ô, ä', () => {
  assert.equal(decodeHtmlEntities('1814&ndash;1905'), '1814–1905');
  assert.equal(decodeHtmlEntities('&laquo;Kjerringen mot str&oslash;mmen&raquo;'), '«Kjerringen mot strømmen»');
  assert.equal(decodeHtmlEntities('&lsquo;p&aring; grunn av&rsquo;'), '‘på grunn av’');
  assert.equal(decodeHtmlEntities('20&deg;&thinsp;C, f&ocirc;r, M&auml;rz'), '20° C, fôr, März');
});
test('numeric entities, decimal and hex; 160 -> space', () => {
  assert.equal(decodeHtmlEntities('id&#233; id&#xE9; id&#xe9;'), 'idé idé idé');
  assert.equal(decodeHtmlEntities('a&#160;b&nbsp;c'), 'a b c');
});
test('&amp; first, as the old decoders: &amp;aring; -> å', () => {
  assert.equal(decodeHtmlEntities('p&amp;aring; &amp; s&aring;'), 'på & så');
});
test('unknown names and invalid codes stay as they are', () => {
  assert.equal(decodeHtmlEntities('&foo; &#0; &#x110000; & alone'), '&foo; &#0; &#x110000; & alone');
});
test('old short lists are covered (same result for å ø æ Å Ø Æ quot lt gt)', () => {
  assert.equal(decodeHtmlEntities('&Aring;&Oslash;&AElig; &quot;x&quot; &lt;y&gt; &#39;z&#x27;'), 'ÅØÆ "x" <y> \'z\'');
});
