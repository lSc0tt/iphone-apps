// artistsphere.app/claim?code=ABCDE-FGH23: a venue takes over the page we made for it from public
// listings. Talks to the claimApi function through /api/claim (functions/claim.js).
(function () {
  var $ = function (s) { return document.querySelector(s); };
  var form = $("[data-form]"), err = $("[data-error]"), venue = $("[data-venue]");
  var code = form.elements.code, email = form.elements.email, password = form.elements.password;
  var button = form.querySelector("button");
  var checked = "";

  function post(path, body) {
    return fetch("/api/claim" + path, {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
    }).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) {
        if (!r.ok) throw new Error(j.error || "Something went wrong. Try again.");
        return j;
      });
    });
  }
  function show(msg) { err.textContent = msg; err.hidden = !msg; }
  var clean = function (s) { return String(s || "").toUpperCase().replace(/[^A-Z0-9]/g, ""); };

  // Shows the venue's name once the code is complete, so they know it's the right one.
  function check() {
    var c = clean(code.value);
    if (c.length !== 10) { venue.hidden = true; checked = ""; return; }
    if (c === checked) return;
    checked = c;
    post("/check", { code: c }).then(function (j) {
      venue.textContent = "You're claiming " + j.name;
      venue.hidden = false;
      show("");
    }).catch(function (e) { venue.hidden = true; show(e.message); });
  }

  var fromLink = new URLSearchParams(location.search).get("code");
  if (fromLink) {
    code.value = fromLink;
    history.replaceState(null, "", "/claim"); // keep the code out of the address bar and history
    check();
  }
  code.addEventListener("input", check);

  form.addEventListener("submit", function (e) {
    e.preventDefault();
    show("");
    if (clean(code.value).length !== 10) return show("Enter the 10-character code from your invite.");
    if (!email.checkValidity() || !email.value) return show("Enter a valid email address.");
    if (password.value.length < 8) return show("Use a password of at least 8 characters.");
    button.disabled = true;
    button.textContent = "Claiming…";
    post("", { code: clean(code.value), email: email.value.trim(), password: password.value }).then(function (j) {
      form.hidden = true;
      $("[data-intro]").hidden = true;
      $("[data-done-title]").textContent = j.name + " is yours";
      $("[data-done-email]").textContent = j.email;
      $("[data-done]").hidden = false;
    }).catch(function (e2) {
      show(e2.message);
      button.disabled = false;
      button.textContent = "Claim venue";
    });
  });
})();
