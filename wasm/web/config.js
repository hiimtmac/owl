// Deployment settings, read by the app at startup. Edit this file (or mount your own over it)
// to point the page at your Owl server; no rebuild is needed.
globalThis.owlConfig = {
  // HB's MagicDNS name on the Owl tailnet, exactly as the CLI's --server host.
  server: "owl.example.ts.net",
  // Empty selects Tailscale's hosted control server. A self-hosted server must allow this
  // page's origin through CORS.
  controlURL: "",
  // The hostname each browser node registers with.
  hostname: "owl-web",
};
