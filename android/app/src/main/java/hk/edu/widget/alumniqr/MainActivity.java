package hk.edu.widget.alumniqr;

import android.appwidget.AppWidgetManager;
import android.content.Intent;
import android.os.Bundle;
import android.view.WindowManager;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.work.WorkInfo;
import androidx.work.WorkManager;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterFragmentActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

public final class MainActivity extends FlutterFragmentActivity {
    private MethodChannel channel;
    private PassStore store;
    private boolean running;
    private boolean queued;
    private boolean failed;
    private ActivityResultLauncher<Intent> enrollment;

    @Override
    protected void onCreate(Bundle state) {
        store = new PassStore(this);
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        enrollment = registerForActivityResult(new ActivityResultContracts.StartActivityForResult(), result -> {
            failed = false;
            notifyDashboard();
        });
        WorkManager.getInstance(this).getWorkInfosForUniqueWorkLiveData(RefreshWorker.NAME)
                .observe(this, jobs -> {
                    running = jobs.stream().anyMatch(job -> job.getState() == WorkInfo.State.RUNNING);
                    queued = jobs.stream().anyMatch(job -> job.getState() == WorkInfo.State.ENQUEUED);
                    failed = !jobs.isEmpty() && jobs.get(0).getState() == WorkInfo.State.FAILED;
                    notifyDashboard();
                });
    }

    private void notifyDashboard() {
        if (channel != null) channel.invokeMethod("changed", null);
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "alumni/card");
        channel.setMethodCallHandler(this::handle);
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        PassStore.Pairing pairing = store.read();
        try {
            switch (call.method) {
                case "state" -> {
                    Map<String, Object> data = new HashMap<>();
                    data.put("paired", pairing != null);
                    data.put("saved", pairing != null && pairing.hasLogin());
                    data.put("verify", pairing != null && pairing.signInRequired());
                    data.put("canRetrySavedLogin", pairing != null && pairing.hasLogin() && pairing.signInRequired());
                    data.put("running", running);
                    data.put("queued", queued);
                    data.put("failed", failed && pairing != null && !pairing.pass().isCurrent());
                    if (pairing != null && pairing.pass().isCurrent()) {
                        data.put("date", pairing.pass().date().toString());
                        data.put("code", pairing.pass().value());
                    }
                    result.success(data);
                }
                case "connect" -> {
                    enrollment.launch(new Intent(this, PortalActivity.class));
                    result.success(null);
                }
                case "refresh" -> {
                    if (Boolean.TRUE.equals(call.argument("force"))) RefreshWorker.enqueue(this, true);
                    else RefreshWorker.enqueueIfDue(this);
                    result.success(null);
                }
                case "retrySavedLogin" -> {
                    if (pairing == null || !pairing.hasLogin() || !pairing.signInRequired()
                            || !store.replace(pairing, pairing.resumed())) {
                        result.error("changed", "The card changed. Try again.", null);
                        return;
                    }
                    RefreshWorker.enqueue(this, true);
                    QrWidget.renderAll(this);
                    result.success(null);
                }
                case "login" -> {
                    String username = call.argument("username");
                    String password = call.argument("password");
                    if (pairing == null || !store.setLogin(pairing, username, password)) {
                        result.error("changed", "The card changed. Try again.", null);
                        return;
                    }
                    if (username != null && (pairing.signInRequired() || !pairing.pass().isCurrent())) {
                        RefreshWorker.enqueue(this, true);
                    }
                    QrWidget.renderAll(this);
                    result.success(null);
                }
                case "pin" -> {
                    AppWidgetManager manager = AppWidgetManager.getInstance(this);
                    result.success(manager.isRequestPinAppWidgetSupported()
                            && manager.requestPinAppWidget(QrWidget.component(this), null, null));
                }
                case "disconnect" -> {
                    PortalSignIn.cancelActive();
                    store.clear();
                    WorkManager.getInstance(this).cancelUniqueWork(RefreshWorker.NAME);
                    QrWidget.renderAll(this);
                    PortalClient.disconnect(() -> result.success(null));
                }
                default -> result.notImplemented();
            }
        } catch (Exception error) {
            result.error("unavailable", "Couldn’t update the card. Try again.", null);
        }
    }
}
