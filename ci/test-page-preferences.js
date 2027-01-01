// Run with node ci/test-page-preferences.js. Exercise the exact page helper
// passed to the renderer, without loading a site or running any user script.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(
    path.join(__dirname, '../chrome/browser/android/kiwi_app_menu_bridge.cc'),
    'utf8');
const helper = source.match(/std::u16string js = uR"JS\(([\s\S]*?)\)JS";/)[1];

function page(url, {amp = false, canonical, type = 'navigate', redirects = 0,
                    referrer = '', viewport = null} = {}) {
  const values = new Map();
  const events = new Map();
  const frames = new Map();
  const visits = [];
  let serial = 0;
  const listen = {
    addEventListener(name, fn) {
      assert(!events.has(name), 'duplicate listener for ' + name);
      events.set(name, fn);
    },
    removeEventListener(name, fn) {
      assert.equal(events.get(name), fn);
      events.delete(name);
    },
  };
  class HTMLDocument {}
  const document = Object.assign(new HTMLDocument(), listen, {
    referrer,
    documentElement: {
      hasAttribute: key => key === 'amp' && amp,
      style: {
        setProperty: (key, value, priority) => values.set(key, [value, priority]),
        removeProperty: key => values.delete(key),
        getPropertyValue: key => values.get(key)?.[0] || '',
        getPropertyPriority: key => values.get(key)?.[1] || '',
      },
    },
    head: {appendChild: tag => { viewport = tag; }},
    createElement: name => ({name}),
    querySelector(selector) {
      if (selector.startsWith('link') && canonical) return {href: canonical};
      if (selector.startsWith('meta')) return viewport;
      return null;
    },
  });
  const window = {
    innerWidth: 400,
    visualViewport: {...listen, width: 400, offsetLeft: 0, scale: 1},
  };
  const location = new URL(url);
  location.replace = target => visits.push(target);
  const context = vm.createContext({
    window, top: window, document, HTMLDocument, URL, location,
    performance: {getEntriesByType: () => [{type, redirectCount: redirects}]},
    requestAnimationFrame: task => { frames.set(++serial, task); return serial; },
    cancelAnimationFrame: id => frames.delete(id),
  });
  return {
    context, values, events, frames, visits, vv: window.visualViewport,
    get viewport() { return viewport; },
    update(wrap, direct) {
      vm.runInContext(helper + '(' + wrap + ',' + direct + ');', context);
    },
    flush() {
      const tasks = [...frames.values()];
      frames.clear();
      for (const task of tasks) task();
    },
  };
}

const article = 'https://news.example/story';
const amp = 'https://amp.news.example/story/amp';
for (const [url, options, enabled, expected] of [
  [amp + '#part', {}, true, [article + '#part']],
  [amp, {}, false, []],
  [amp, {amp: false}, true, []],
  [amp, {canonical: amp + '#different'}, true, []],
  [amp, {type: 'back_forward'}, true, []],
  [amp, {redirects: 1}, true, []],
  [amp, {referrer: article}, true, []],
  [amp, {canonical: 'https://other.example/story'}, true, []],
  [amp, {canonical: 'http://news.example/story'}, true, []],
  [amp, {canonical: 'https://guest@news.example/story'}, true, []],
  [amp, {canonical: 'https://news.example:8443/story'}, true, []],
  [amp, {canonical: 'invalid'}, true, []],
  ['https://news-example.cdn.ampproject.org/c/s/news.example/story',
    {amp: false}, true, [article]],
  ['https://www.google.com/amp/s/news.example/story', {}, true, [article]],
  ['https://www.google.com/amp/s/mismatch.example/story', {}, true, []],
]) {
  const p = page(url, {amp: true, canonical: article, ...options});
  p.update(false, enabled);
  p.update(false, enabled);
  assert.deepEqual(p.visits, expected, JSON.stringify({url, options}));
}

const search = page('https://www.google.com/search?q=running');
search.update(false, true);
search.update(false, true);
const link = {
  href: 'https://www.google.com/amp/s/news.example/story',
  getAttribute: () => article, removeAttribute() {}, closest() { return this; },
};
search.events.get('click')({isTrusted: true, target: link});
assert.equal(link.href, article);
search.update(false, false);
assert.equal(search.events.size, 0);

const p = page(article);
p.values.set('max-width', ['70em', 'important']);
p.update(true, true);
p.update(true, true);
assert.equal(p.events.size, 2);
Object.assign(p.vv, {scale: 2, width: 200, offsetLeft: 60});
p.events.get('resize')();
p.events.get('scroll')();
assert.equal(p.frames.size, 1);
p.flush();
assert.equal(p.values.get('max-width')[0], '200px');
assert.equal(p.values.get('translate')[0], '60px');
Object.assign(p.vv, {scale: 1, width: 400, offsetLeft: 0});
p.events.get('resize')();
p.flush();
assert.deepEqual([...p.values], [['max-width', ['70em', 'important']]]);
Object.assign(p.vv, {scale: 2, width: 200, offsetLeft: 60});
p.events.get('resize')();
p.flush();
p.events.get('scroll')();
p.update(false, true);
assert.equal(p.frames.size + p.events.size, 0);
assert.deepEqual([...p.values], [['max-width', ['70em', 'important']]]);

for (const host of ['chromewebstore.google.com', 'chrome.google.com/webstore']) {
  for (const viewport of [null, {content: 'width=device-width'}]) {
    const store = page('https://' + host + '/detail/item', {viewport});
    store.update(true, true);
    assert.equal(store.viewport.content, 'width=1024');
    assert.equal(store.events.size, 0);
  }
}
const ordinary = page('https://chromewebstore.google.com.example/');
ordinary.update(false, true);
assert.equal(ordinary.viewport, null);
const child = page(amp, {amp: true, canonical: article});
child.context.top = {};
child.update(true, true);
assert.equal(child.events.size + child.visits.length, 0);
console.log('AMP navigation and links, zoom, cleanup, store viewport and subframes passed');
