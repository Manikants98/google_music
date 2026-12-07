const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getMessaging } = require("firebase-admin/messaging");

initializeApp();

exports.notifyAdminOnNewUser = onDocumentCreated(
  "admin_alerts/{alertId}",
  async (event) => {
    const snap = event.data;
    if (!snap) return;

    const data = snap.data() || {};
    const uid = String(data.uid || event.params.alertId || "");
    const title = String(data.title || "New User Registered • Google Music");
    const body = String(
      data.body || "A new user has signed in to Google Music.",
    );

    await getMessaging().send({
      topic: "admin_alerts",
      notification: {
        title,
        body,
      },
      data: {
        type: String(data.type || "new_user_registration"),
        uid,
        title,
        body,
      },
      android: {
        priority: "high",
        notification: {
          channelId: "admin_alerts",
          clickAction: "FLUTTER_NOTIFICATION_CLICK",
        },
      },
    });
  },
);
