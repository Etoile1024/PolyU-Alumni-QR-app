package hk.edu.widget.alumniqr;

import android.content.Context;

import androidx.annotation.NonNull;
import androidx.work.Constraints;
import androidx.work.Data;
import androidx.work.ExistingWorkPolicy;
import androidx.work.NetworkType;
import androidx.work.OneTimeWorkRequest;
import androidx.work.WorkManager;
import androidx.work.Worker;
import androidx.work.WorkerParameters;

import org.json.JSONException;

import java.io.IOException;
import java.security.GeneralSecurityException;

public final class RefreshWorker extends Worker {
    static final String NAME = "refresh-campus-pass";
    private static final String FORCE = "force";
    private volatile PortalSignIn signIn;

    public RefreshWorker(@NonNull Context context, @NonNull WorkerParameters parameters) {
        super(context, parameters);
    }

    static void enqueue(Context context, boolean force) {
        OneTimeWorkRequest work = new OneTimeWorkRequest.Builder(RefreshWorker.class)
                .setConstraints(new Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setInputData(new Data.Builder().putBoolean(FORCE, force).build())
                .build();
        WorkManager.getInstance(context).enqueueUniqueWork(NAME, ExistingWorkPolicy.KEEP, work);
    }

    static void enqueueIfDue(Context context) {
        PassStore.Pairing pairing = new PassStore(context).read();
        if (pairing != null && !pairing.signInRequired() && !pairing.pass().isCurrent()) {
            enqueue(context, false);
        }
    }

    @Override
    public void onStopped() {
        PortalSignIn pending = signIn;
        if (pending != null) pending.cancel();
    }

    @NonNull
    @Override
    public Result doWork() {
        Context context = getApplicationContext();
        PassStore store = new PassStore(context);
        PassStore.Pairing pairing = store.read();
        if (pairing == null || pairing.signInRequired()
                || pairing.pass().isCurrent() && !getInputData().getBoolean(FORCE, false)) {
            return Result.success();
        }

        try {
            PortalClient client = new PortalClient();
            CampusPass pass;
            try {
                pass = client.refresh(pairing);
            } catch (PortalClient.SignInRequired expired) {
                if (!pairing.hasLogin()) return pause(store, pairing);
                // Check for a session on every retry before sending another password.
                if (pairing.inSignInCooldown(System.currentTimeMillis())) return retryNetwork();
                signIn = new PortalSignIn(store, pairing);
                if (isStopped()) return Result.success();
                PortalSignIn.Result outcome = signIn.run(context);
                pairing = signIn.currentPairing();
                if (outcome == PortalSignIn.Result.CANCELLED || isStopped()) return Result.success();
                if (outcome == PortalSignIn.Result.RETRY) return retryNetwork();
                if (outcome == PortalSignIn.Result.VERIFY) return pause(store, pairing);
                if (!pairing.equals(store.read())) return Result.success();
                try {
                    pass = client.refresh(pairing);
                } catch (PortalClient.SignInRequired sessionPending) {
                    return retryNetwork();
                }
            }
            if (!isStopped() && store.replace(pairing, pairing.withPass(pass))) {
                QrWidget.renderAll(context);
            }
            return Result.success();
        } catch (PortalClient.AccountChanged error) {
            return pause(store, pairing);
        } catch (IOException error) {
            return retryNetwork();
        } catch (GeneralSecurityException | JSONException | RuntimeException error) {
            return Result.failure();
        }
    }

    private Result pause(PassStore store, PassStore.Pairing pairing) {
        try {
            if (!isStopped() && store.replace(pairing, pairing.paused())) {
                QrWidget.renderAll(getApplicationContext());
            }
        } catch (GeneralSecurityException | IOException error) {
            return Result.failure();
        }
        return Result.failure();
    }

    private Result retryNetwork() {
        // The default 30-second exponential backoff gives an interrupted login time to recover.
        return getRunAttemptCount() < 4 ? Result.retry() : Result.failure();
    }
}
