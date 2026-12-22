package hk.edu.widget.alumniqr;

import android.webkit.CookieManager;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;

final class PortalClient {
    static final String HOST = "alumportal.polyu.edu.hk";
    static final String ORIGIN = "https://" + HOST;
    static final String ECARD = ORIGIN + "/enus/secure/myecard";
    private static final String SESSION = ORIGIN + "/api/auth/session";
    private static final String QR = ORIGIN + "/api/secure/query/apicall/genCampusAccessQr";
    private static final int MAX_JSON_BYTES = 64 * 1024;
    private static final Object COOKIE_LOCK = new Object();
    private static long cookieGeneration;
    private static boolean clearingCookies;

    private record Cookies(long generation, String header) {}
    record Session(String account, Cookies qrCookies) {}

    static class SignInRequired extends IOException {}
    static class AccountChanged extends IOException {}
    static class SessionChanged extends IOException {}

    Session session() throws IOException, JSONException {
        Cookies earlier = currentCookies(SESSION);
        JSONObject data = request(SESSION, earlier, null);
        JSONObject user = data.optJSONObject("user");
        if (user == null || !(user.opt("email") instanceof String email) || email.trim().isEmpty()) {
            throw new SignInRequired();
        }
        Cookies qrCookies = currentCookies(QR);
        if (earlier.generation() != qrCookies.generation()) {
            throw new SessionChanged();
        }
        return new Session(email.trim().toLowerCase(Locale.ROOT), qrCookies);
    }

    CampusPass refresh(PassStore.Pairing pairing) throws IOException, JSONException {
        Session session = session();
        if (!pairing.account().equals(session.account())) throw new AccountChanged();
        JSONObject body = new JSONObject().put("alumniid", pairing.pass().alumniId());
        CampusPass pass = CampusPass.fromResponse(request(QR, session.qrCookies(), body));
        if (!pass.alumniId().equals(pairing.pass().alumniId())) throw new AccountChanged();
        if (!pass.isCurrent()) {
            throw new JSONException("Unexpected campus pass");
        }
        return pass;
    }

    static void disconnect(Runnable onComplete) {
        synchronized (COOKIE_LOCK) {
            cookieGeneration++;
            clearingCookies = true;
            CookieManager browser = CookieManager.getInstance();
            browser.removeAllCookies(removed -> {
                browser.flush();
                synchronized (COOKIE_LOCK) {
                    clearingCookies = false;
                }
                onComplete.run();
            });
        }
    }

    private static Cookies currentCookies(String address) throws IOException {
        synchronized (COOKIE_LOCK) {
            if (clearingCookies) {
                throw new SessionChanged();
            }
            String header = CookieManager.getInstance().getCookie(address);
            if (header == null) {
                throw new SignInRequired();
            }
            return new Cookies(cookieGeneration, header);
        }
    }

    private JSONObject request(String address, Cookies cookies, JSONObject body) throws IOException, JSONException {
        if (!cookies.equals(currentCookies(address))) {
            throw new SessionChanged();
        }
        HttpsURLConnection connection = (HttpsURLConnection) new URL(address).openConnection();
        try {
            connection.setConnectTimeout(10_000);
            connection.setReadTimeout(15_000);
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setRequestProperty("Accept", "application/json");
            connection.setRequestProperty("Cookie", cookies.header());
            connection.setRequestProperty("Referer", ECARD);
            if (body != null) {
                connection.setRequestMethod("POST");
                connection.setRequestProperty("Content-Type", "application/json");
                connection.setRequestProperty("Origin", ORIGIN);
                connection.setDoOutput(true);
                byte[] bytes = body.toString().getBytes(StandardCharsets.UTF_8);
                connection.setFixedLengthStreamingMode(bytes.length);
                try (OutputStream output = connection.getOutputStream()) {
                    output.write(bytes);
                }
            }

            int status = connection.getResponseCode();
            if (status == 401 || status == 403 || status >= 300 && status < 400) {
                throw new SignInRequired();
            }
            if (status != 200) {
                throw new IOException("Portal returned HTTP " + status);
            }
            String type = connection.getContentType();
            if (type == null || !type.toLowerCase(Locale.ROOT).startsWith("application/json")) {
                throw new JSONException("Portal response was not JSON");
            }
            synchronized (COOKIE_LOCK) {
                if (!cookies.equals(currentCookies(address))) {
                    throw new SessionChanged();
                }
                CookieManager browser = CookieManager.getInstance();
                for (var header : connection.getHeaderFields().entrySet()) {
                    if ("Set-Cookie".equalsIgnoreCase(header.getKey())) {
                        for (String cookie : header.getValue()) {
                            browser.setCookie(address, cookie);
                        }
                    }
                }
                browser.flush();
            }
            try (InputStream input = connection.getInputStream()) {
                ByteArrayOutputStream output = new ByteArrayOutputStream();
                byte[] buffer = new byte[4096];
                int size;
                while ((size = input.read(buffer)) != -1) {
                    if (output.size() + size > MAX_JSON_BYTES) {
                        throw new IOException("Portal response was too large");
                    }
                    output.write(buffer, 0, size);
                }
                return new JSONObject(new String(output.toByteArray(), StandardCharsets.UTF_8));
            }
        } finally {
            connection.disconnect();
        }
    }
}
