// The vote pages are drawn for this width in Figma.
const DESIGN_WIDTH = 360;
// Shortest screen, in design pixels, that still shows a whole vote page.
const MIN_DESIGN_HEIGHT = 604;
const MAX_ZOOM = 1.5;

/** How much larger than the design the vote pages are shown on this screen. */
export function pollZoom(width, height) {
  const zoom = Math.min(width / DESIGN_WIDTH, height / MIN_DESIGN_HEIGHT, MAX_ZOOM);
  // Never smaller than the design: text and buttons must stay easy to use.
  return Math.max(zoom, 1);
}

/** Keeps --poll-zoom (see .poll-page in styles.css) in step with the screen. */
export function followScreenWidth() {
  const root = document.documentElement;
  const update = () => {
    const zoom = pollZoom(root.clientWidth, root.clientHeight);
    root.style.setProperty('--poll-zoom', zoom.toFixed(4));
  };
  update();
  window.addEventListener('resize', update);
}
