package hk.edu.widget.alumniqr;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.view.View;
import android.widget.RemoteViews;

import java.time.format.DateTimeFormatter;
import java.util.Locale;

public final class QrWidget extends AppWidgetProvider {
    private static final String MIDNIGHT = "hk.edu.widget.alumniqr.MIDNIGHT";
    private static final DateTimeFormatter DAY = DateTimeFormatter.ofPattern("d MMM");

    static ComponentName component(Context context) {
        return new ComponentName(context, QrWidget.class);
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        renderAll(context);
        RefreshWorker.enqueueIfDue(context);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id, Bundle options) {
        renderAll(context);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        super.onReceive(context, intent);
        String action = intent.getAction();
        if (MIDNIGHT.equals(action) || Intent.ACTION_BOOT_COMPLETED.equals(action)
                || Intent.ACTION_TIME_CHANGED.equals(action)) {
            if (AppWidgetManager.getInstance(context).getAppWidgetIds(component(context)).length != 0) {
                renderAll(context);
                RefreshWorker.enqueueIfDue(context);
            }
        }
    }

    @Override
    public void onDisabled(Context context) {
        context.getSystemService(AlarmManager.class).cancel(midnightIntent(context));
    }

    static void renderAll(Context context) {
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        int[] ids = manager.getAppWidgetIds(component(context));
        if (ids.length == 0) {
            return;
        }

        PassStore.Pairing pairing = new PassStore(context).read();
        CampusPass pass = pairing == null ? null : pairing.pass();
        Bitmap qr = pass != null && pass.isCurrent() ? pass.bitmap() : null;
        RemoteViews views = new RemoteViews(context.getPackageName(), R.layout.qr_widget);
        if (qr != null) {
            views.setImageViewBitmap(R.id.widget_qr, qr);
            views.setViewVisibility(R.id.widget_qr, View.VISIBLE);
            views.setViewVisibility(R.id.widget_icon, View.GONE);
            views.setTextViewText(R.id.widget_status, context.getString(
                    R.string.widget_today, pass.date().format(DAY.withLocale(Locale.getDefault()))));
        } else {
            views.setViewVisibility(R.id.widget_qr, View.GONE);
            views.setViewVisibility(R.id.widget_icon, View.VISIBLE);
            int status = pairing == null ? R.string.widget_connect : R.string.widget_waiting;
            if (pairing != null && pairing.signInRequired()) status = R.string.widget_verify;
            views.setTextViewText(R.id.widget_status, context.getString(status));
        }
        PendingIntent open = PendingIntent.getActivity(context, 0, new Intent(context, MainActivity.class),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        views.setOnClickPendingIntent(android.R.id.background, open);
        manager.updateAppWidget(ids, views);
        scheduleMidnight(context);
    }

    private static void scheduleMidnight(Context context) {
        long midnight = CampusPass.today().plusDays(1).atStartOfDay(CampusPass.CAMPUS_TIME)
                .toInstant().toEpochMilli();
        context.getSystemService(AlarmManager.class)
                .setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, midnight, midnightIntent(context));
    }

    private static PendingIntent midnightIntent(Context context) {
        return PendingIntent.getBroadcast(context, 1, new Intent(context, QrWidget.class).setAction(MIDNIGHT),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }
}
