// Opens the page again when a newer EOCAlert has been deployed, so nobody keeps
// using an old one: in a browser, and in the phone apps, which show the same pages.
// It checks every 30 seconds while the page is on screen, and when it comes back
// into view, such as when the app is reopened.
(() => {
  const { buildId, buildIdUrl } = document.currentScript.dataset;

  async function check() {
    if (document.visibilityState !== "visible") return;
    try {
      const response = await fetch(buildIdUrl, { cache: "no-store" });
      if (!response.ok || (await response.text()).trim() === buildId) return;
    } catch {
      return; // can't reach the site: try again next time
    }
    // Not location.reload(), which would send a form again if this page came from one.
    location.replace(location.pathname + location.search);
  }

  setInterval(check, 30_000);
  document.addEventListener("visibilitychange", check);
})();
