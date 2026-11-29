/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** Optional absolute server URL when the web client is hosted elsewhere (default: same origin). */
  readonly VITE_API_BASE?: string;
}

// hls.js ships a "light" build (no EME / alt-audio / subtitle parsing – none of which we use)
// without its own type declarations; it has the same API as the full build.
declare module 'hls.js/light' {
  import Hls from 'hls.js';
  export default Hls;
}
