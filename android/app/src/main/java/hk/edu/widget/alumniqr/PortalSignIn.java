package hk.edu.widget.alumniqr;

import android.annotation.SuppressLint;
import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.WebMessage;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.IOException;
import java.lang.ref.WeakReference;
import java.security.GeneralSecurityException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

// The worker waits off the UI thread. All WebView operations run on the main looper.
final class PortalSignIn extends WebViewClient {
    private static final String START = PortalClient.ORIGIN + "/api/auth/csrf";
    private static final String IDENTITY = "https://puauth.polyu.edu.hk";
    private static final String REALM = "/realms/iam-alumni-id";
    private static final String ADFS = "https://adfs.polyu.edu.hk";
    private static final String AUTHORIZE = "/adfs/oauth2/authorize/";
    private static final String RETURN = IDENTITY + REALM + "/broker/adfs/endpoint";

    private static final String START_LOGIN = """
            (async () => {
                if (location.href !== 'https://alumportal.polyu.edu.hk/api/auth/csrf') return;
                const {csrfToken} = await (await fetch('/api/auth/csrf', {cache: 'no-store'})).json();
                if (!csrfToken) return;
                const response = await fetch('/api/auth/signin/keycloak?ui_locales=en', {
                    method: 'POST',
                    body: new URLSearchParams({
                        csrfToken, callbackUrl: location.origin + '/enus/secure', json: 'true'
                    })
                });
                const target = new URL((await response.json()).url);
                if (target.origin === 'https://puauth.polyu.edu.hk' &&
                    target.pathname === '/realms/iam-alumni-id/protocol/openid-connect/auth' &&
                    target.searchParams.get('redirect_uri') === location.origin + '/api/auth/callback/keycloak') {
                    location.replace(target.href);
                }
            })();
            """;
    private static final String CHOOSE_NETID = """
            (() => {
                const link = document.getElementById('social-adfs');
                if (!link || link.origin !== 'https://puauth.polyu.edu.hk' ||
                    link.pathname !== '/realms/iam-alumni-id/broker/adfs/login') return false;
                location.replace(link.href);
                return true;
            })()
            """;
    // The password is sent separately via an origin-bound message, never embedded in script source.
    private static final String PREPARE_FORM = """
            (() => {
                const form = document.getElementById('loginForm');
                const user = document.getElementById('userNameInput');
                const password = document.getElementById('passwordInput');
                const submit = document.getElementById('submitButton');
                function valid() {
                    if (location.origin !== 'https://adfs.polyu.edu.hk' ||
                        location.pathname !== '/adfs/oauth2/authorize/' ||
                        !form || form.method !== 'post' || !submit ||
                        user?.form !== form || password?.form !== form || password.type !== 'password') return false;
                    const action = new URL(form.action);
                    return action.origin === location.origin && action.pathname === location.pathname &&
                        action.searchParams.get('redirect_uri') ===
                            'https://puauth.polyu.edu.hk/realms/iam-alumni-id/broker/adfs/endpoint';
                }
                if (!valid()) return false;
                window.addEventListener('message', event => {
                    if (!valid()) return;
                    const login = JSON.parse(event.data);
                    user.value = login.netId;
                    password.value = login.password;
                    submit.click();
                }, {once: true});
                return true;
            })()
            """;

    enum Result { SUCCESS, VERIFY, RETRY, CANCELLED }

    private static WeakReference<PortalSignIn> active = new WeakReference<>(null);
    private static int foregroundPortals;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final CountDownLatch completed = new CountDownLatch(1);
    private final PassStore store;
    private final PassStore.Pairing pairing;
    private WebView browser;
    private volatile Result result;
    private boolean started;
    private boolean choseNetId;
    private volatile boolean submitted;

    PortalSignIn(PassStore store, PassStore.Pairing pairing) {
        this.store = store;
        this.pairing = pairing;
    }

    static void portalOpened() {
        foregroundPortals++;
        cancelActive();
    }

    static void portalClosed() {
        foregroundPortals--;
    }

    static void cancelActive() {
        PortalSignIn pending = active.get();
        if (pending != null) pending.finish(Result.CANCELLED);
    }

    Result run(Context context) {
        main.post(() -> start(context));
        try {
            completed.await(65, TimeUnit.SECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
        } finally {
            cancel();
        }
        return result == null ? Result.RETRY : result;
    }

    void cancel() {
        main.post(() -> finish(Result.CANCELLED));
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void start(Context context) {
        if (result != null || active.get() != null || foregroundPortals != 0 || !pairing.equals(store.read())) {
            finish(Result.CANCELLED);
            return;
        }
        active = new WeakReference<>(this);
        try {
            WebView.setWebContentsDebuggingEnabled(false);
            browser = new WebView(context);
            browser.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
            WebSettings settings = browser.getSettings();
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false);
            browser.setWebViewClient(this);
            main.postDelayed(() -> finish(submitted ? Result.VERIFY : Result.RETRY), 60_000);
            browser.loadUrl(START);
        } catch (RuntimeException error) {
            finish(Result.RETRY);
        }
    }

    private void finish(Result outcome) {
        if (result != null) return;
        result = outcome;
        if (active.get() == this) active.clear();
        main.removeCallbacksAndMessages(null);
        WebView view = browser;
        browser = null;
        // Release WebView after the current navigation callback returns.
        if (view != null) main.post(view::destroy);
        completed.countDown();
    }

    private static boolean allowed(Uri uri) {
        if (!"https".equals(uri.getScheme())) return false;
        String origin = "https://" + uri.getEncodedAuthority();
        String path = uri.getEncodedPath();
        if (PortalClient.ORIGIN.equals(origin)) return true;
        if (IDENTITY.equals(origin)) return path != null && path.startsWith(REALM + "/");
        return ADFS.equals(origin) && AUTHORIZE.equals(path) && RETURN.equals(uri.getQueryParameter("redirect_uri"));
    }

    @Override
    public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
        if (!request.isForMainFrame() || allowed(request.getUrl())) return false;
        main.post(() -> finish(Result.VERIFY));
        return true;
    }

    @Override
    public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
        if (request.isForMainFrame()) finish(submitted ? Result.VERIFY : Result.RETRY);
    }

    @Override
    public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
        finish(submitted ? Result.VERIFY : Result.RETRY);
        return true;
    }

    @Override
    public void onPageFinished(WebView view, String url) {
        if (view != browser || !url.equals(view.getUrl())) return;
        Uri uri = Uri.parse(url);
        if (!allowed(uri)) {
            finish(Result.VERIFY);
        } else if (url.equals(START) && !started) {
            started = true;
            view.evaluateJavascript(START_LOGIN, null);
        } else if (started && url.startsWith(PortalClient.ORIGIN + "/enus/secure")) {
            finish(Result.SUCCESS);
        } else if (!choseNetId && url.startsWith(IDENTITY + REALM + "/protocol/openid-connect/auth")) {
            choseNetId = true;
            view.evaluateJavascript(CHOOSE_NETID, ok -> {
                if (!"true".equals(ok)) finish(Result.VERIFY);
            });
        } else if (choseNetId && !submitted && url.startsWith(ADFS + AUTHORIZE)) {
            view.evaluateJavascript(PREPARE_FORM, ok -> submit(view, url, ok));
        } else {
            finish(Result.VERIFY);
        }
    }

    private void submit(WebView view, String url, String ready) {
        if (view != browser || submitted || !url.equals(view.getUrl())) return;
        if (!"true".equals(ready)) {
            finish(Result.VERIFY);
            return;
        }
        try {
            String login = store.beginSignIn(pairing);
            if (login == null) {
                finish(Result.CANCELLED);
                return;
            }
            submitted = true;
            view.postWebMessage(new WebMessage(login), Uri.parse(ADFS));
        } catch (GeneralSecurityException | IOException | RuntimeException error) {
            finish(Result.VERIFY);
        }
    }

    PassStore.Pairing currentPairing() {
        return submitted ? pairing.paused() : pairing;
    }
}
