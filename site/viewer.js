const viewer = document.querySelector('#reader');
const board = viewer.querySelector('.board');
const image = board.querySelector('img');
const zoom = viewer.querySelector('.zoom');
const shots = viewer.showModal ? [...document.querySelectorAll('a.shot')] : [];
let origin, position, current, drag;

function visibleShots() {
  return shots.filter(shot => !shot.closest('[hidden], details:not([open])'));
}
function setZoom(large) {
  board.classList.toggle('large', large);
  zoom.textContent = large ? 'Fit screen' : 'Zoom 2×';
  const visible = visibleShots();
  viewer.querySelector('.hint').textContent = large
    ? 'Drag or use arrow keys to pan.'
    : `Screen ${visible.indexOf(current) + 1} of ${visible.length}`;
  // Start above and slightly right of center so the top readings are in view.
  board.scrollLeft = (board.scrollWidth - board.clientWidth) * .55;
  board.scrollTop = (board.scrollHeight - board.clientHeight) / 4;
}
function show(shot) {
  current = shot;
  const thumb = shot.querySelector('img');
  const width = thumb.getAttribute('width');
  const height = thumb.getAttribute('height');
  image.width = Number(width);
  image.height = Number(height);
  image.src = shot.href;
  image.alt = thumb.alt;
  viewer.style.setProperty('--capture-width', `${width}px`);
  viewer.querySelector('.model').textContent = `${shot.dataset.watch} · ${width} × ${height} px capture`;
  viewer.querySelector('h2').textContent = shot.dataset.name;
  viewer.querySelector('.meaning').textContent = shot.dataset.reading;
  if (!viewer.open) viewer.showModal();
  setZoom(false);
}
function step(by) {
  const visible = visibleShots();
  const i = (visible.indexOf(current) + by + visible.length) % visible.length;
  const next = visible[i];
  history.replaceState({ watch: next.id, from: origin.id }, '');
  show(next);
}
for (const shot of shots) {
  shot.setAttribute('aria-haspopup', 'dialog');
  shot.setAttribute('role', 'button');
  shot.addEventListener('keydown', event => {
    if (event.key !== ' ') return;
    event.preventDefault();
    shot.click();
  });
  shot.addEventListener('click', event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    origin = shot;
    position = scrollY;
    history.pushState({ watch: shot.id, from: shot.id }, '');
    show(shot);
  });
}

// One history entry per visit to the viewer, including when comparing screens.
viewer.querySelector('.close').addEventListener('click', () => history.back());
viewer.addEventListener('cancel', event => {
  event.preventDefault();
  history.back();
});
viewer.addEventListener('click', event => {
  if (event.target === viewer) history.back();
});
function restore() {
  const state = history.state;
  if (state?.watch) {
    origin = document.getElementById(state.from);
    position = scrollY;
    const shot = document.getElementById(state.watch);
    for (const link of [origin, shot]) {
      const details = link.closest('details');
      if (details) details.open = true;
    }
    show(shot);
  } else if (viewer.open) {
    viewer.close();
  }
}
// Fragment navigation can reset focus after popstate, before the close event.
viewer.addEventListener('close', () => {
  if (viewer.open) return;
  origin.focus({ preventScroll: true });
  scrollTo(0, position);
});
window.addEventListener('popstate', restore);
restore();
viewer.querySelector('.prev').addEventListener('click', () => step(-1));
viewer.querySelector('.next').addEventListener('click', () => step(1));
zoom.addEventListener('click', () => setZoom(!board.classList.contains('large')));
viewer.addEventListener('keydown', event => {
  if (event.ctrlKey || event.metaKey || event.altKey) return;
  const dx = Number(event.key === 'ArrowRight') - Number(event.key === 'ArrowLeft');
  const dy = Number(event.key === 'ArrowDown') - Number(event.key === 'ArrowUp');
  if (dx || dy) {
    event.preventDefault();
    if (board.classList.contains('large')) board.scrollBy(dx * 80, dy * 80);
    else if (dx) step(dx);
  }
});

// Keep the image under the pointer and stop on release, even after a quick swipe.
board.addEventListener('pointerdown', event => {
  if (!event.isPrimary || event.button !== 0 || !board.classList.contains('large')) return;
  board.setPointerCapture(event.pointerId);
  drag = { id: event.pointerId, x: event.clientX + board.scrollLeft, y: event.clientY + board.scrollTop };
});
// A fast swipe otherwise consumes the next tap to cancel native momentum.
board.addEventListener('touchmove', event => {
  if (drag && event.touches.length === 1) event.preventDefault();
}, { passive: false });
board.addEventListener('pointermove', event => {
  if (drag?.id === event.pointerId) board.scrollTo(drag.x - event.clientX, drag.y - event.clientY);
});
board.addEventListener('lostpointercapture', () => { drag = null; });
