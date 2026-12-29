package com.godot.game;

import android.Manifest;
import android.app.AlarmManager;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.util.Log;

import androidx.annotation.Keep;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.Calendar;

/**
 * Daily local reminder bridge for Godot (JavaClassWrapper) on Android.
 * Mirrors the iOS LocalNotificationPlugin API contract used by ReminderService.
 */
@Keep
public final class DailyReminderBridge {
	private static final String TAG = "DailyReminderBridge";
	private static final String PREFS_NAME = "stimpad_reminders";
	private static final String KEY_DENIED = "notif_denied";
	private static final int REQ_CODE_NOTIFICATIONS = 4102;
	private static final int MAX_SCHEDULE_SLOTS = 10;
	private static final int BASE_REQUEST_CODE = 5200;

	private static volatile String permissionResult = "";
	private static volatile String openedJson = "";

	private DailyReminderBridge() {
	}

	public static String getPermissionStatus() {
		if (Build.VERSION.SDK_INT < 33) {
			return "authorized";
		}
		GodotApp activity = GodotApp.getInstance();
		if (activity == null) {
			return "not_determined";
		}
		int granted = ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS);
		if (granted == PackageManager.PERMISSION_GRANTED) {
			setDenied(activity, false);
			return "authorized";
		}
		if (isDenied(activity)) {
			return "denied";
		}
		return "not_determined";
	}

	public static void requestPermission() {
		permissionResult = "";
		if (Build.VERSION.SDK_INT < 33) {
			permissionResult = "authorized";
			return;
		}
		GodotApp activity = GodotApp.getInstance();
		if (activity == null) {
			permissionResult = "denied";
			return;
		}
		int granted = ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS);
		if (granted == PackageManager.PERMISSION_GRANTED) {
			setDenied(activity, false);
			permissionResult = "authorized";
			return;
		}
		activity.runOnUiThread(() -> ActivityCompat.requestPermissions(
			activity,
			new String[] { Manifest.permission.POST_NOTIFICATIONS },
			REQ_CODE_NOTIFICATIONS
		));
	}

	public static void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
		if (requestCode != REQ_CODE_NOTIFICATIONS) {
			return;
		}
		GodotApp activity = GodotApp.getInstance();
		boolean granted = grantResults != null && grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED;
		if (activity != null) {
			setDenied(activity, !granted);
		}
		permissionResult = granted ? "authorized" : "denied";
	}

	public static String takePermissionResult() {
		String out = permissionResult;
		permissionResult = "";
		return out == null ? "" : out;
	}

	public static boolean scheduleJson(String jsonArrayStr) {
		GodotApp activity = GodotApp.getInstance();
		if (activity == null || jsonArrayStr == null || jsonArrayStr.isEmpty()) {
			return false;
		}
		cancelAll();
		AlarmManager alarmManager = (AlarmManager) activity.getSystemService(Context.ALARM_SERVICE);
		if (alarmManager == null) {
			return false;
		}
		try {
			JSONArray items = new JSONArray(jsonArrayStr);
			long nowMs = System.currentTimeMillis();
			int count = Math.min(items.length(), MAX_SCHEDULE_SLOTS);
			for (int i = 0; i < count; i++) {
				JSONObject item = items.getJSONObject(i);
				int year = item.optInt("year", 0);
				int month = item.optInt("month", 1);
				int day = item.optInt("day", 1);
				int hour = item.optInt("hour", 20);
				int minute = item.optInt("minute", 0);
				String title = item.optString("title", "StimPad");
				String body = item.optString("body", "");

				Calendar cal = Calendar.getInstance();
				cal.set(Calendar.YEAR, year);
				cal.set(Calendar.MONTH, month - 1);
				cal.set(Calendar.DAY_OF_MONTH, day);
				cal.set(Calendar.HOUR_OF_DAY, hour);
				cal.set(Calendar.MINUTE, minute);
				cal.set(Calendar.SECOND, 0);
				cal.set(Calendar.MILLISECOND, 0);
				long triggerMs = cal.getTimeInMillis();
				if (triggerMs <= nowMs) {
					continue;
				}

				Intent intent = new Intent(activity, DailyReminderReceiver.class);
				intent.putExtra(DailyReminderReceiver.EXTRA_TITLE, title);
				intent.putExtra(DailyReminderReceiver.EXTRA_BODY, body);
				intent.putExtra(DailyReminderReceiver.EXTRA_HOUR, hour);
				intent.putExtra(DailyReminderReceiver.EXTRA_NOTIFICATION_ID, BASE_REQUEST_CODE + i);

				int piFlags = PendingIntent.FLAG_UPDATE_CURRENT;
				if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
					piFlags |= PendingIntent.FLAG_IMMUTABLE;
				}
				PendingIntent pi = PendingIntent.getBroadcast(activity, BASE_REQUEST_CODE + i, intent, piFlags);
				if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
					alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerMs, pi);
				} else {
					alarmManager.set(AlarmManager.RTC_WAKEUP, triggerMs, pi);
				}
			}
			return true;
		} catch (Exception e) {
			Log.w(TAG, "scheduleJson failed: " + e.getMessage());
			return false;
		}
	}

	public static void cancelAll() {
		GodotApp activity = GodotApp.getInstance();
		if (activity == null) {
			return;
		}
		AlarmManager alarmManager = (AlarmManager) activity.getSystemService(Context.ALARM_SERVICE);
		if (alarmManager != null) {
			int piFlags = PendingIntent.FLAG_NO_CREATE;
			if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
				piFlags |= PendingIntent.FLAG_IMMUTABLE;
			}
			for (int i = 0; i < MAX_SCHEDULE_SLOTS; i++) {
				Intent intent = new Intent(activity, DailyReminderReceiver.class);
				PendingIntent pi = PendingIntent.getBroadcast(activity, BASE_REQUEST_CODE + i, intent, piFlags);
				if (pi != null) {
					alarmManager.cancel(pi);
					pi.cancel();
				}
			}
		}
		NotificationManager nm = (NotificationManager) activity.getSystemService(Context.NOTIFICATION_SERVICE);
		if (nm != null) {
			nm.cancelAll();
		}
	}

	public static void handleLaunchIntent(Intent intent) {
		if (intent == null || !intent.getBooleanExtra(DailyReminderReceiver.LAUNCH_FLAG, false)) {
			return;
		}
		long token = intent.getLongExtra(DailyReminderReceiver.LAUNCH_TOKEN, System.currentTimeMillis());
		int hour = intent.getIntExtra(DailyReminderReceiver.LAUNCH_HOUR, 20);
		intent.removeExtra(DailyReminderReceiver.LAUNCH_FLAG);
		try {
			JSONObject obj = new JSONObject();
			obj.put("token", token);
			obj.put("hour", hour);
			openedJson = obj.toString();
		} catch (Exception e) {
			Log.w(TAG, "handleLaunchIntent failed: " + e.getMessage());
		}
	}

	public static String takeOpenedJson() {
		String out = openedJson;
		openedJson = "";
		return out == null ? "" : out;
	}

	private static boolean isDenied(Context context) {
		SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
		return prefs.getBoolean(KEY_DENIED, false);
	}

	private static void setDenied(Context context, boolean denied) {
		SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
		prefs.edit().putBoolean(KEY_DENIED, denied).apply();
	}
}
