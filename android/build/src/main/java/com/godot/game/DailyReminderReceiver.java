package com.godot.game;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.util.Log;

import androidx.annotation.Keep;
import androidx.core.content.ContextCompat;

/**
 * Fires local daily reminder notifications scheduled by DailyReminderBridge.
 */
@Keep
public class DailyReminderReceiver extends BroadcastReceiver {
	private static final String TAG = "DailyReminderReceiver";
	public static final String CHANNEL_ID = "stimpad_daily_reminder";
	public static final String EXTRA_TITLE = "title";
	public static final String EXTRA_BODY = "body";
	public static final String EXTRA_HOUR = "hour";
	public static final String EXTRA_NOTIFICATION_ID = "notification_id";

	public static final String LAUNCH_FLAG = "stimpad_reminder_open";
	public static final String LAUNCH_HOUR = "stimpad_reminder_hour";
	public static final String LAUNCH_TOKEN = "stimpad_reminder_token";

	@Override
	public void onReceive(Context context, Intent intent) {
		if (context == null || intent == null) {
			return;
		}
		if (Build.VERSION.SDK_INT >= 33) {
			int granted = ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS);
			if (granted != PackageManager.PERMISSION_GRANTED) {
				Log.i(TAG, "POST_NOTIFICATIONS not granted; skipping reminder");
				return;
			}
		}
		NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
		if (manager == null) {
			return;
		}
		ensureChannel(manager);

		String title = intent.getStringExtra(EXTRA_TITLE);
		if (title == null || title.isEmpty()) {
			title = "StimPad";
		}
		String body = intent.getStringExtra(EXTRA_BODY);
		if (body == null) {
			body = "";
		}
		int hour = intent.getIntExtra(EXTRA_HOUR, 20);
		int notifId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 1000);

		Intent launchIntent = new Intent(context, GodotApp.class);
		launchIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
		launchIntent.putExtra(LAUNCH_FLAG, true);
		launchIntent.putExtra(LAUNCH_HOUR, hour);
		launchIntent.putExtra(LAUNCH_TOKEN, System.currentTimeMillis());

		int piFlags = PendingIntent.FLAG_UPDATE_CURRENT;
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
			piFlags |= PendingIntent.FLAG_IMMUTABLE;
		}
		PendingIntent contentIntent = PendingIntent.getActivity(context, notifId, launchIntent, piFlags);

		Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
			? new Notification.Builder(context, CHANNEL_ID)
			: new Notification.Builder(context);

		int smallIcon = context.getApplicationInfo().icon;
		if (smallIcon == 0) {
			smallIcon = android.R.drawable.ic_lock_idle_alarm;
		}
		builder.setSmallIcon(smallIcon)
			.setContentTitle(title)
			.setContentText(body)
			.setAutoCancel(true)
			.setContentIntent(contentIntent);

		try {
			manager.notify(notifId, builder.build());
		} catch (SecurityException e) {
			Log.w(TAG, "notify failed: " + e.getMessage());
		}
	}

	private static void ensureChannel(NotificationManager manager) {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
			return;
		}
		if (manager.getNotificationChannel(CHANNEL_ID) != null) {
			return;
		}
		NotificationChannel channel = new NotificationChannel(
			CHANNEL_ID,
			"Daily sound reminder",
			NotificationManager.IMPORTANCE_DEFAULT
		);
		channel.setDescription("Quiet daily reminder featuring today's free sound.");
		manager.createNotificationChannel(channel);
	}
}
