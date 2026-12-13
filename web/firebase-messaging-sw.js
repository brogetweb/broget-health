/* FCM uses a separate scope; application and health records are never cached. */
importScripts('/firebase-push-config.js');
importScripts('https://www.gstatic.com/firebasejs/12.6.0/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/12.6.0/firebase-messaging-compat.js');
firebase.initializeApp(self.HEALTH_FIREBASE_CONFIG);
firebase.messaging();
// Notification payloads are displayed by FCM. fcmOptions.link opens the inbox;
// no second showNotification handler is registered (avoids duplicate popups).
