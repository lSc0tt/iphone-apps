# Firestore reads documents into plain maps (no reflection on model classes), so nothing of ours
# needs keeping. Stripe, Firebase and Media3 ship their own consumer rules.
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.slf4j.**
