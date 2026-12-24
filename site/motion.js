const film = document.querySelector('#film');
const video = film.querySelector('video');
const screens = document.querySelector('#screens');
const startFilm = document.querySelector('#start-film');
const toggle = document.querySelector('#toggle');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const narrow = matchMedia(video.querySelector('source').media);

function showScreens() {
  video.pause();
  film.hidden = true;
  screens.hidden = false;
}
function playFilm() {
  screens.hidden = true;
  film.hidden = false;
  video.play().catch(error => {
    if (error.name !== 'AbortError') showScreens();
  });
}
function replayFilm() {
  video.currentTime = 0;
  playFilm();
}

if (video.canPlayType('video/mp4')) {
  startFilm.hidden = false;
  startFilm.addEventListener('click', () => {
    replayFilm();
    toggle.focus();
  });
  toggle.addEventListener('click', () => video.paused ? playFilm() : video.pause());
  document.querySelector('#replay').addEventListener('click', replayFilm);
  document.querySelector('#still').addEventListener('click', () => {
    showScreens();
    screens.querySelector('.shot').focus();
  });
  video.addEventListener('play', () => { toggle.textContent = 'Pause'; });
  video.addEventListener('pause', () => { toggle.textContent = 'Play'; });
  // Failed <source> requests don't bubble to the video, and play() can stay pending.
  function unavailable() {
    showScreens();
    startFilm.hidden = true;
  }
  video.addEventListener('error', unavailable);
  video.querySelector('source:last-of-type').addEventListener('error', unavailable);
  reduced.addEventListener('change', () => {
    if (reduced.matches) showScreens();
  });
  // Source media queries are evaluated on load, not when a phone rotates.
  narrow.addEventListener('change', () => {
    const resume = !video.paused;
    const time = video.currentTime;
    video.load();
    video.currentTime = time;
    if (resume) playFilm();
  });
  if (!reduced.matches && !screens.contains(document.getElementById(location.hash.slice(1)))) playFilm();
}
