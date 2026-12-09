// A buyer's tickets: artistsphere.app/t/<order id>. Stripe sends buyers here after paying, and
// the email links here. The order ID is the secret, so the page isn't indexed or referred.
(function () {
  var $ = function (s) { return document.querySelector(s); };
  var main = $("main");
  var id = location.pathname.split("/")[2] || "";
  var tries = 0;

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

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  }

  function done() {
    main.removeAttribute("aria-busy");
    $("[data-loading]").hidden = true;
  }

  function missing(msg) {
    done();
    if (msg) $("[data-missing-text]").textContent = msg;
    $("[data-missing]").hidden = false;
  }

  /** The QR code is an SVG drawn by our own server (functions/tickets.js). */
  function qr(svgText) {
    var doc = new DOMParser().parseFromString(svgText, "image/svg+xml");
    var svg = doc.documentElement;
    if (!svg || svg.nodeName.toLowerCase() !== "svg") return el("div");
    svg.setAttribute("role", "img");
    svg.setAttribute("aria-label", "Ticket QR code");
    return document.importNode(svg, true);
  }

  function pass(t, o) {
    var li = el("li", "pass" + (t.status === "valid" ? "" : " spent"));
    var code = el("div", "qr");
    code.appendChild(qr(t.qr));
    li.appendChild(code);
    var info = el("div", "info");
    info.appendChild(el("span", "name", t.tierName));
    info.appendChild(el("span", "sub", "Ticket " + t.n + " of " + t.of + (o.name ? " · " + o.name : "")));
    info.appendChild(el("span", "code", t.short));
    if (t.status === "used") info.appendChild(el("span", "left", "Scanned at the door"));
    if (t.status === "void") info.appendChild(el("span", "left out", "No longer valid"));
    li.appendChild(info);
    return li;
  }

  function receipt(o) {
    var dl = $("[data-receipt]");
    function row(label, value, cls) {
      var d = el("div", cls);
      d.appendChild(el("dt", null, label));
      d.appendChild(el("dd", null, value));
      dl.appendChild(d);
    }
    o.lines.forEach(function (l) { row(l.qty + " × " + l.name, money(l.qty * l.price)); });
    row("Service fee", money(o.fee));
    row("Paid", money(o.total), "sum last");
    dl.hidden = false;
  }

  function render(o) {
    var e = o.event || {};
    $("[data-title]").textContent = e.title || "Event";
    if (e.startsAt) $("[data-when]").textContent = when(e);
    var p = e.place || {};
    $("[data-place]").textContent = [p.name, p.address].filter(Boolean).join(" · ");
    var help = $("[data-help]");
    var notice = $("[data-notice]");

    if (o.status === "paid") {
      document.title = "Your tickets: " + e.title + " · Artist Sphere";
      help.textContent = "Show these at the door, on your phone or printed. Bookmark this page: we've also emailed you the link.";
      var list = $("[data-passes]");
      o.tickets.forEach(function (t) { list.appendChild(pass(t, o)); });
      receipt(o);
      if (e.status === "cancelled") {
        notice.textContent = "This event was cancelled. The artist or venue will be in touch about a refund.";
        notice.hidden = false;
      }
    } else if (o.status === "refunded" || o.status === "disputed") {
      help.textContent = o.status === "refunded"
        ? "This order was refunded, so these tickets no longer work. The money goes back to your card in 5 to 10 days."
        : "This payment was disputed with your bank, so these tickets no longer work.";
    } else if (o.status === "expired" || o.status === "failed") {
      help.textContent = "This checkout didn't go through, so you weren't charged.";
      if (e.id) {
        var a = el("a", null, "Try again");
        a.href = "/e/" + e.id;
        help.appendChild(document.createTextNode(" "));
        help.appendChild(a);
      }
    }
    $("[data-order]").hidden = false;
  }

  function load() {
    fetch("/api/tickets/order?id=" + encodeURIComponent(id))
      .then(function (r) {
        return r.json().catch(function () { return {}; }).then(function (j) {
          if (!r.ok) throw new Error(j.error || "");
          return j;
        });
      })
      .then(function (o) {
        // Just back from Stripe: the payment can take a few seconds to confirm.
        if (o.status === "pending") {
          tries++;
          if (tries <= 15) {
            $("[data-loading]").textContent = "Confirming your payment…";
            setTimeout(load, 2000);
            return;
          }
          return missing("Your payment is still being confirmed. Refresh this page in a minute, or check your email.");
        }
        done();
        render(o);
      })
      .catch(function (err) { missing(err.message); });
  }

  if (!/^[a-f0-9]{32}$/.test(id)) missing();
  else load();
})();
