// An event's ticket page: artistsphere.app/e/<event id>. Pick tickets, then pay on Stripe's
// Checkout page. The API is functions/tickets.js (ticketsApi), on this site through Hosting.
(function () {
  var $ = function (s) { return document.querySelector(s); };
  var main = $("main");
  var id = location.pathname.split("/")[2] || "";
  var event = null;
  var qty = {};

  // Same as ticketQuote() in functions/common.js: Artist Sphere's 5% + 99¢ a ticket plus Stripe's
  // 2.9% + 30¢, paid by the buyer. The server's number is the one charged; this is the preview.
  function quote(amount, count) {
    var net = amount + Math.floor((amount * 50 + 500) / 1000) + 99 * count + 30;
    var total = Math.floor((net * 1000 + (1000 - 29) - 1) / (1000 - 29));
    return { fee: total - amount, total: total };
  }

  function money(cents) {
    return (cents / 100).toLocaleString("en-US", { style: "currency", currency: "USD" });
  }

  function when(e) {
    var d = new Date(e.startsAt);
    try {
      return d.toLocaleString("en-US", {
        weekday: "long", month: "long", day: "numeric", year: "numeric",
        hour: "numeric", minute: "2-digit", timeZone: e.timeZone, timeZoneName: "short",
      });
    } catch (err) {
      return d.toLocaleString();
    }
  }

  function api(path, body) {
    return fetch("/api/tickets/" + path, body ? {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
    } : {}).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) {
        if (!r.ok) throw new Error(j.error || "Something went wrong. Try again.");
        return j;
      });
    });
  }

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  }

  function showError(msg) {
    var e = $("[data-error]");
    e.textContent = msg || "";
    e.hidden = !msg;
  }

  function done() {
    main.removeAttribute("aria-busy");
    $("[data-loading]").hidden = true;
  }

  function count() {
    return Object.keys(qty).reduce(function (s, k) { return s + qty[k]; }, 0);
  }

  function update() {
    var n = count();
    var subtotal = event.tiers.reduce(function (s, t) { return s + (qty[t.id] || 0) * t.price; }, 0);
    var q = quote(subtotal, n);
    $("[data-receipt]").hidden = n === 0;
    $("[data-count]").textContent = n === 1 ? "1 ticket" : n + " tickets";
    $("[data-subtotal]").textContent = money(subtotal);
    $("[data-fee]").textContent = money(q.fee);
    $("[data-total]").textContent = money(q.total);
    var pay = $("[data-pay]");
    pay.disabled = n === 0;
    pay.textContent = n === 0 ? "Choose your tickets" : "Check out · " + money(q.total);
    event.tiers.forEach(function (t) {
      var row = document.getElementById("tier-" + t.id);
      if (!row) return;
      row.querySelector("output").textContent = String(qty[t.id] || 0);
      row.querySelector("[data-minus]").disabled = !qty[t.id];
      row.querySelector("[data-plus]").disabled = (qty[t.id] || 0) >= t.left || n >= event.maxPerOrder;
    });
  }

  function tierRow(t) {
    var li = el("li", "tier");
    li.id = "tier-" + t.id;
    var info = el("div", "info");
    info.appendChild(el("span", "name", t.name));
    // The all-in price first (the FTC's fee rule for live-event tickets), then how it breaks down.
    var allIn = t.allIn || quote(t.price, 1).total;
    info.appendChild(el("span", "price", money(allIn) + " incl. fees"));
    info.appendChild(el("span", "sub", money(t.price) + " ticket + " + money(allIn - t.price) + " service fee"));
    if (t.details) info.appendChild(el("span", "sub", t.details));
    if (t.left === 0) info.appendChild(el("span", "left out", "Sold out"));
    else if (t.left <= 10) info.appendChild(el("span", "left", "Only " + t.left + " left"));
    li.appendChild(info);

    if (t.left > 0) {
      var step = el("div", "stepper");
      var minus = el("button", null, "−");
      minus.type = "button";
      minus.setAttribute("data-minus", "");
      minus.setAttribute("aria-label", "One fewer " + t.name);
      var out = el("output", null, "0");
      out.setAttribute("aria-live", "polite");
      out.setAttribute("aria-label", t.name + " tickets");
      var plus = el("button", null, "+");
      plus.type = "button";
      plus.setAttribute("data-plus", "");
      plus.setAttribute("aria-label", "One more " + t.name);
      minus.addEventListener("click", function () { qty[t.id] = Math.max(0, (qty[t.id] || 0) - 1); update(); });
      plus.addEventListener("click", function () { qty[t.id] = (qty[t.id] || 0) + 1; update(); });
      step.appendChild(minus);
      step.appendChild(out);
      step.appendChild(plus);
      li.appendChild(step);
    }
    return li;
  }

  function render(e) {
    event = e;
    document.title = e.title + " · Tickets · Artist Sphere";
    $("[data-host]").textContent = e.hostName ? (e.hostRole === "venue" ? "At " : "From ") + e.hostName : "";
    $("[data-title]").textContent = e.title;
    $("[data-when]").textContent = when(e);
    var p = e.place || {};
    $("[data-place]").textContent = [p.name, p.address].filter(Boolean).join(" · ");
    $("[data-map]").href = "https://maps.apple.com/?ll=" + p.latitude + "," + p.longitude + "&q=" + encodeURIComponent(p.name || "");
    $("[data-details]").textContent = e.details;

    var notice = {
      cancelled: "This event was cancelled.",
      paused: "Tickets aren't on sale right now. Check back later.",
      past: "This event has already happened.",
    }[e.status];
    var anyLeft = e.tiers.some(function (t) { return t.left > 0; });
    if (!notice && !anyLeft) notice = "Sold out.";
    if (notice) {
      $("[data-notice]").textContent = notice;
      $("[data-notice]").hidden = false;
    }
    if (e.status === "onSale" && anyLeft) {
      var list = $("[data-tiers]");
      e.tiers.forEach(function (t) { list.appendChild(tierRow(t)); });
      $("[data-buy]").hidden = false;
      update();
    }
    $("[data-event]").hidden = false;
  }

  $("[data-buy]").addEventListener("submit", function (ev) {
    ev.preventDefault();
    showError("");
    var name = $("[data-name]").value.trim();
    if (!name) {
      showError("Type the name for the guest list.");
      $("[data-name]").focus();
      return;
    }
    var items = Object.keys(qty).filter(function (k) { return qty[k] > 0; }).map(function (k) { return { tierId: k, qty: qty[k] }; });
    var pay = $("[data-pay]");
    pay.disabled = true;
    pay.textContent = "Opening checkout…";
    api("checkout", { eventId: id, items: items, name: name }).then(function (r) {
      location.href = r.url;
    }).catch(function (err) {
      showError(err.message);
      update();
    });
  });

  // Back from Stripe without paying: let go of the held tickets now rather than in 30 minutes.
  var back = new URLSearchParams(location.search).get("back");
  var ready = back
    ? api("cancel", { order: back }).catch(function () {}).then(function () { history.replaceState(null, "", location.pathname); })
    : Promise.resolve();

  ready.then(function () { return api("event?id=" + encodeURIComponent(id)); })
    .then(function (e) { done(); render(e); })
    .catch(function () { done(); $("[data-missing]").hidden = false; });
})();
