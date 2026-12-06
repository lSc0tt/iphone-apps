// Artist Sphere website: the phone menu, and the App Store badge once the app is live.
(function () {
  // The FAQ used to be part of the home page.
  if (location.pathname === "/" && location.hash === "#faq") return location.replace("/faq");

  var menu = document.querySelector(".menu");
  var sidebar = document.getElementById("sidebar");
  var scrim = document.querySelector(".scrim");
  var page = document.querySelector(".page");

  function setOpen(open) {
    sidebar.classList.toggle("open", open);
    if (page) page.inert = open; // keep Tab inside the open menu
    scrim.classList.toggle("open", open);
    document.body.classList.toggle("locked", open);
    menu.setAttribute("aria-expanded", String(open));
    if (open) sidebar.querySelector("a").focus();
    else menu.focus();
  }

  if (menu && sidebar && scrim) {
    menu.addEventListener("click", function () { setOpen(!sidebar.classList.contains("open")); });
    scrim.addEventListener("click", function () { setOpen(false); });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape" && sidebar.classList.contains("open")) setOpen(false);
    });
    // Close the drawer if the window grows past phone size while it's open.
    matchMedia("(min-width: 901px)").addEventListener("change", function (e) {
      if (e.matches && sidebar.classList.contains("open")) setOpen(false);
    });
  }

  // Swap "Coming soon" for Apple's official badge once the link is in config.js.
  var url = window.ARTIST_SPHERE && window.ARTIST_SPHERE.appStoreUrl;
  if (!url) return;
  document.querySelectorAll("[data-get]").forEach(function (get) {
    get.innerHTML =
      '<a class="badge" href="' + url + '">' +
      '<img src="https://tools.applemarketingtools.com/api/badges/download-on-the-app-store/black/en-us" ' +
      'alt="Download on the App Store" width="168" height="56"></a>' +
      '<span class="note">Free, for iPhone</span>';
  });
})();
