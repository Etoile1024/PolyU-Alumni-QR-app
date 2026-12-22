package hk.edu.widget.alumniqr;

import android.annotation.SuppressLint;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.ComponentActivity;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class PortalActivity extends ComponentActivity {
    private static final String BRIDGE = "AlumniPassBridge";
    private static final Set<String> PORTAL_ORIGIN = Set.of(PortalClient.ORIGIN);
    private static final Set<String> LOGIN_HOSTS = Set.of(
            PortalClient.HOST, "puauth.polyu.edu.hk", "adfs.polyu.edu.hk", "idportal.polyu.edu.hk");

    private final ExecutorService enrollment = Executors.newSingleThreadExecutor();
    private PassStore store;
    private WebView portalWebView;
    private boolean connecting;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        boolean darkMode = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView())
                .setAppearanceLightNavigationBars(!darkMode);
        setContentView(R.layout.activity_portal);
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root), (view, insets) -> {
            var padding = insets.getInsets(WindowInsetsCompat.Type.systemBars()
                    | WindowInsetsCompat.Type.displayCutout() | WindowInsetsCompat.Type.ime());
            view.setPadding(padding.left, padding.top, padding.right, padding.bottom);
            return insets;
        });

        store = new PassStore(this);
        findViewById(R.id.close_portal).setOnClickListener(view -> finish());
        openPortal();
    }

    @Override
    protected void onDestroy() {
        destroyWebView();
        enrollment.shutdownNow();
        super.onDestroy();
    }

    @SuppressLint("RequiresFeature") // Both WebView features are checked before use.
    private void openPortal() {
        if (portalWebView != null) {
            return;
        }
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)
                || !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            Toast.makeText(this, R.string.update_webview, Toast.LENGTH_LONG).show();
            finish();
            return;
        }

        String script;
        try (InputStream source = getAssets().open("connect_portal.js")) {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[1024];
            int size;
            while ((size = source.read(buffer)) != -1) {
                bytes.write(buffer, 0, size);
            }
            script = new String(bytes.toByteArray(), StandardCharsets.UTF_8);
        } catch (IOException error) {
            portalError(R.string.portal_connect_failed);
            finish();
            return;
        }
        WebView browser = new WebView(this);
        PortalSignIn.portalOpened();
        portalWebView = browser;
        browser.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_YES);
        configurePortal(browser);
        WebViewCompat.addWebMessageListener(browser, BRIDGE, PORTAL_ORIGIN,
                (view, message, origin, mainFrame, proxy) -> {
                    if (mainFrame && PortalClient.ORIGIN.equals(origin.toString())) {
                        receivePass(view, message.getData());
                    }
                });
        WebViewCompat.addDocumentStartJavaScript(browser, script, PORTAL_ORIGIN);
        FrameLayout container = findViewById(R.id.browser_container);
        container.addView(browser, new FrameLayout.LayoutParams(-1, -1));
        setPortalStatus(R.string.portal_help);
        browser.loadUrl(PortalClient.ECARD);
    }

    @SuppressWarnings("SetJavaScriptEnabled")
    private void configurePortal(WebView browser) {
        WebView.setWebContentsDebuggingEnabled(false);
        var settings = browser.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false);
        browser.setWebChromeClient(new WebChromeClient());

        browser.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                boolean blocked = request.isForMainFrame() && !isPortalNavigation(request.getUrl());
                if (blocked) {
                    setPortalStatus(R.string.portal_link_blocked);
                }
                return blocked;
            }

            @Override
            public void onPageStarted(WebView view, String address, Bitmap icon) {
                if (!isPortalNavigation(Uri.parse(address))) {
                    view.stopLoading();
                    setPortalStatus(R.string.portal_link_blocked);
                }
            }
        });
    }

    private static boolean isPortalNavigation(Uri address) {
        return "https".equals(address.getScheme())
                && address.getHost() != null && LOGIN_HOSTS.contains(address.getHost())
                && address.getUserInfo() == null && (address.getPort() == -1 || address.getPort() == 443);
    }

    private void receivePass(WebView browser, String response) {
        if (portalWebView != browser || connecting || response == null || response.length() > 2048) {
            return;
        }
        CampusPass pass;
        try {
            pass = CampusPass.fromResponse(new JSONObject(response));
            if (!pass.isCurrent()) {
                setPortalStatus(R.string.pair_failed_code_date);
                return;
            }
        } catch (JSONException | RuntimeException error) {
            setPortalStatus(R.string.portal_connect_failed);
            return;
        }

        connecting = true;
        setPortalStatus(R.string.reading_pass);
        enrollment.execute(() -> {
            try {
                PortalClient.Session session = new PortalClient().session();
                runOnUiThread(() -> finishPairing(browser, session, pass));
            } catch (IOException | JSONException | RuntimeException error) {
                runOnUiThread(() -> {
                    if (portalWebView == browser) {
                        connecting = false;
                        setPortalStatus(R.string.portal_connect_failed);
                    }
                });
            }
        });
    }

    private void finishPairing(WebView browser, PortalClient.Session session, CampusPass pass) {
        if (portalWebView != browser || isFinishing() || isDestroyed()) {
            return;
        }
        connecting = false;
        try {
            store.save(new PassStore.Pairing(session.account(), pass));
            QrWidget.renderAll(this);
            setResult(RESULT_OK);
            finish();
        } catch (GeneralSecurityException | IOException error) {
            setPortalStatus(R.string.portal_connect_failed);
        }
    }

    private void destroyWebView() {
        if (portalWebView != null) {
            WebView browser = portalWebView;
            portalWebView = null;
            connecting = false;
            FrameLayout container = findViewById(R.id.browser_container);
            container.removeView(browser);
            browser.stopLoading();
            browser.destroy();
            PortalSignIn.portalClosed();
        }
    }

    private void setPortalStatus(int message) {
        ((TextView) findViewById(R.id.portal_status)).setText(message);
    }

    private void portalError(int message) {
        Toast.makeText(this, message, Toast.LENGTH_LONG).show();
    }

}
