// Artist Sphere's web app settings. None of these are secrets: the Firebase web config is how the
// app finds the project (the security rules and App Check are what protect it), and the reCAPTCHA
// site key and the push (VAPID) public key are public by design. Paid keys (Stripe's secret key,
// Google Maps) live only in Firebase Secret Manager and are used by the Cloud Functions.

export const firebaseConfig = {
  apiKey: "AIzaSyDjh1Zju4Hv2C8evhOawiyIr6-VlHTbA64",
  // Sign-in runs on artistsphere.app itself (Hosting serves /__/auth/), so the Apple popup isn't
  // a third-party page. On localhost it falls back to the firebaseapp.com domain.
  authDomain: location.hostname === "artistsphere.app" ? "artistsphere.app" : "giga-451c3.firebaseapp.com",
  projectId: "giga-451c3",
  storageBucket: "giga-451c3.firebasestorage.app",
  messagingSenderId: "435207390327",
  appId: "1:435207390327:web:34c9de7d016b7eefe0b272",
};

/**
 * App Check for the web: a reCAPTCHA Enterprise site key (Firebase console → App Check → Apps →
 * Artist Sphere Web → reCAPTCHA Enterprise). The Cloud Functions (payments, tickets, map search)
 * refuse calls without App Check, so those stay off on the web until this is filled in. See
 * README → "Artist Sphere on the web".
 */
export const recaptchaEnterpriseKey = "";

/**
 * Web push: Firebase console → Project settings → Cloud Messaging → Web configuration → Web Push
 * certificates → Generate key pair; paste the public key here. Empty: no pushes in the browser
 * (everything else updates live while the app is open).
 */
export const vapidKey = "";

export const LEGAL = {
  privacy: "https://artistsphere.app/privacy",
  terms: "https://artistsphere.app/terms",
  support: "https://artistsphere.app/support",
};
