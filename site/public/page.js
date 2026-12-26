// Nothing here is needed to read the page. It turns the arrow keys into a remote, lets the room take on the light of
// what is on the screen, and puts the visitor's own device first.
(() => {
  const all = (query, from = document) => [...from.querySelectorAll(query)];
  const still = matchMedia('(prefers-reduced-motion: reduce)');

  // Screens: one list that scrolls sideways, links that name what is in it, and lamps that light the room.
  function setUp(list) {
    const slides = [...list.children];
    const links = slides.map((slide) => document.querySelector(`a[href="#${slide.id}"]`));
    const lamps = all('.lamp', list.closest('.set, .scene').querySelector('.lamps'));
    let now = 0;
    links[now].setAttribute('aria-current', 'true');

    const fetch = (index) => {
      const pictures = [slides[index], lamps[index]].filter(Boolean).flatMap((part) => all('img', part));
      pictures.forEach((picture) => { picture.loading = 'eager' });
    };

    const show = (index) => {
      if (index === now || !slides[index]) {
        return;
      }

      links[now].removeAttribute('aria-current');
      links[index].setAttribute('aria-current', 'true');
      now = index;
      const lamp = lamps[Math.min(index, lamps.length - 1)];
      const light = () => now === index && lamps.forEach((other) => other.classList.toggle('is-on', other === lamp));
      fetch(index);
      lamp.querySelector('img').decode().then(light, light);
      fetch((index + 1) % slides.length);
    };

    // As a TV does it: the next picture is there at once, and the last one fades over it.
    const go = (index) => {
      const next = (index + slides.length) % slides.length;
      if (next === now) {
        return;
      }

      const last = slides[now].querySelector('img');
      if (!still.matches) {
        const was = last.cloneNode();
        was.removeAttribute('loading');
        was.alt = '';
        was.src = last.currentSrc;
        was.srcset = '';
        was.className = 'was';
        was.style.borderRadius = getComputedStyle(list).borderRadius;
        was.addEventListener('animationend', () => was.remove());
        list.parentElement.append(was);
      }

      show(next);
      list.scrollTo({ left: next * list.clientWidth, behavior: 'instant' });
    };

    list.addEventListener('scroll', () => show(Math.round(list.scrollLeft / list.clientWidth)), { passive: true });
    links.forEach((link, index) => link.addEventListener('click', (event) => {
      event.preventDefault();
      go(index);
    }));
    addEventListener('resize', () => list.scrollTo({ left: now * list.clientWidth, behavior: 'instant' }));
    return { list, count: slides.length, move: (by) => go(now + by), go, warmUp: () => fetch(1) };
  }

  const [tv, phone] = all('.screens').map(setUp);
  addEventListener('load', () => setTimeout(tv.warmUp, 300));

  // The remote. Left and right work wherever one is while the TV can be seen; numbers once the TV has the frame.
  const typed = document.querySelector('.typed');
  let hide;

  const isSeen = (element) => {
    const { top, bottom } = element.getBoundingClientRect();
    return bottom > 120 && top < innerHeight - 120;
  };

  addEventListener('keydown', (event) => {
    if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey) {
      return;
    }

    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (step) {
      const remote = [tv, phone].find(({ list }) => list.contains(document.activeElement)) || [tv, phone].find(({ list }) => isSeen(list));
      if (!remote) {
        return;
      }

      event.preventDefault();
      remote.list.focus({ preventScroll: true, focusVisible: true });
      remote.move(step);
      return;
    }

    if (document.activeElement === tv.list && event.key >= '1' && event.key <= String(tv.count)) {
      typed.textContent = event.key;
      typed.classList.add('is-on');
      clearTimeout(hide);
      hide = setTimeout(() => typed.classList.remove('is-on'), 900);
      setTimeout(() => tv.go(event.key - 1), 350);
    }
  });

  const hint = document.querySelector('.hint');
  hint.textContent = matchMedia('(hover: hover)').matches ? 'Try the arrow keys, then a number.' : 'Swipe the picture, or press a number.';
  hint.hidden = false;

  // The light switch. It starts as the visitor's device has it.
  const root = document.documentElement;
  const button = document.querySelector('.switch');
  const bright = matchMedia('(prefers-color-scheme: light)');
  const isLight = () => (root.dataset.light ? root.dataset.light === 'on' : bright.matches);
  const bars = all('meta[name=theme-color]');
  const colours = bars.map((bar) => bar.content);
  const mark = () => {
    button.setAttribute('aria-checked', isLight());
    bars.forEach((bar, index) => { bar.content = root.dataset.light ? colours[isLight() ? 1 : 0] : colours[index] });
  };

  button.setAttribute('role', 'switch');
  button.hidden = false;
  bright.addEventListener('change', mark);
  mark();
  button.addEventListener('click', async () => {
    const next = isLight() ? 'off' : 'on';
    const turn = () => {
      root.dataset.light = next;
      mark();
    };

    // The room by day is fetched only now, if it is needed at all.
    const rooms = all(next === 'on' ? '.sunlit img' : '.lamp.is-on img').filter((picture) => isSeen(picture.closest('.scene, .set')));
    const ready = rooms.map((picture) => {
      picture.loading = 'eager';
      return picture.decode().catch(() => {});
    });
    await Promise.race([Promise.all(ready), new Promise((done) => setTimeout(done, 1500))]);
    document.startViewTransition && !still.matches ? document.startViewTransition(turn) : turn();
  });

  // The visitor's own device.
  const agent = navigator.userAgent;
  const kinds = [
    ['firetv', /AFT\w+|Fire TV/],
    ['samsung', /Tizen/],
    ['lg', /Web0S|webOS/],
    ['androidtv', /Android.*(TV|BRAVIA|SHIELD)/],
    ['android', /Android/],
    ['ios', /iPhone|iPad|iPod/],
    ['windows', /Windows NT/],
    ['mac', /Macintosh/],
    ['linux', /Linux x86_64|X11; .*Linux/],
  ];
  const found = kinds.find(([, sign]) => sign.test(agent));
  const kind = found && (found[0] === 'mac' && navigator.maxTouchPoints > 1 ? 'ios' : found[0]);
  const row = kind && document.getElementById(kind);
  if (!row) {
    return;
  }

  const tag = Object.assign(document.createElement('p'), { className: 'tag', textContent: 'What you are using now' });
  row.classList.add('yours');
  row.prepend(tag);
  row.parentElement.prepend(row);
  if (kind !== 'lg') {
    const own = document.getElementById('own');
    const short = { android: 'Android', ios: /iPhone/.test(agent) ? 'iPhone' : 'iPad' }[kind] || row.dataset.short;
    own.textContent = `Get it for ${short}`;
    own.hash = kind;
    const others = document.getElementById('others');
    others.textContent = 'Other devices';
    others.hash = 'get';
  }
})();
