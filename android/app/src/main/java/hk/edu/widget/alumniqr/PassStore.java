package hk.edu.widget.alumniqr;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.concurrent.TimeUnit;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

final class PassStore {
    private static final String KEY_ALIAS = "alumni-pass-v1";
    private static final String PREFS = "alumni_pass";
    private static final String ENTRY = "pass";
    private static final int IV_LENGTH = 12;
    private static final long SIGN_IN_COOLDOWN = TimeUnit.MINUTES.toMillis(5);
    private static final Object LOCK = new Object();

    record Pairing(String account, CampusPass pass, String sealedLogin, boolean signInRequired,
                   long lastSignInAt) {
        Pairing(String account, CampusPass pass) {
            this(account, pass, "", false, 0);
        }

        boolean hasLogin() {
            return !sealedLogin.isEmpty();
        }

        Pairing withPass(CampusPass updated) {
            return new Pairing(account, updated, sealedLogin, false, 0);
        }

        Pairing paused() {
            return new Pairing(account, pass, sealedLogin, true, 0);
        }

        Pairing resumed() {
            return new Pairing(account, pass, sealedLogin, false, 0);
        }

        Pairing signInStarted(long now) {
            return new Pairing(account, pass, sealedLogin, false, now);
        }

        boolean inSignInCooldown(long now) {
            return lastSignInAt > 0 && now >= lastSignInAt && now - lastSignInAt < SIGN_IN_COOLDOWN;
        }
    }

    private final SharedPreferences preferences;

    PassStore(Context context) {
        preferences = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    Pairing read() {
        synchronized (LOCK) {
            return readLocked();
        }
    }

    void save(Pairing pairing) throws GeneralSecurityException, IOException {
        synchronized (LOCK) {
            Pairing previous = readLocked();
            if (previous != null && previous.account().equals(pairing.account())
                    && previous.pass().alumniId().equals(pairing.pass().alumniId())) {
                pairing = previous.withPass(pairing.pass());
            }
            saveLocked(pairing);
        }
    }

    boolean setLogin(Pairing expected, String netId, String password)
            throws GeneralSecurityException, IOException, JSONException {
        synchronized (LOCK) {
            String sealed = "";
            if (netId != null) {
                JSONObject login = new JSONObject().put("netId", netId).put("password", password);
                sealed = encrypt(login);
            }
            return replace(expected, new Pairing(expected.account(), expected.pass(), sealed,
                    sealed.isEmpty() && expected.signInRequired(), 0));
        }
    }

    // Keep retries from resending a password immediately after an interrupted sign-in.
    String beginSignIn(Pairing expected, Pairing started) throws GeneralSecurityException, IOException {
        synchronized (LOCK) {
            if (!expected.hasLogin() || expected.signInRequired() || expected.inSignInCooldown(started.lastSignInAt())
                    || !expected.equals(readLocked())) {
                return null;
            }
            String login = decrypt(expected.sealedLogin());
            saveLocked(started);
            return login;
        }
    }

    boolean replace(Pairing previous, Pairing next) throws GeneralSecurityException, IOException {
        synchronized (LOCK) {
            if (!previous.equals(readLocked())) {
                return false;
            }
            saveLocked(next);
            return true;
        }
    }

    void clear() {
        synchronized (LOCK) {
            preferences.edit().remove(ENTRY).commit();
        }
    }

    private Pairing readLocked() {
        String saved = preferences.getString(ENTRY, null);
        if (saved == null) {
            return null;
        }
        try {
            JSONObject data = new JSONObject(decrypt(saved));
            return new Pairing(data.getString("account"), CampusPass.fromResponse(data),
                    data.optString("login", ""), data.optBoolean("signInRequired", false),
                    data.optLong("lastSignInAt", 0));
        } catch (GeneralSecurityException | IOException | JSONException | RuntimeException error) {
            return null;
        }
    }

    private void saveLocked(Pairing pairing) throws GeneralSecurityException, IOException {
        CampusPass pass = pairing.pass();
        JSONObject data = new JSONObject();
        try {
            data.put("account", pairing.account());
            data.put("alumniId", pass.alumniId());
            data.put("accessDate", pass.date().toString());
            data.put("qrCode", pass.value());
            data.put("login", pairing.sealedLogin());
            data.put("signInRequired", pairing.signInRequired());
            data.put("lastSignInAt", pairing.lastSignInAt());
        } catch (JSONException error) {
            throw new IOException(error);
        }

        if (!preferences.edit().putString(ENTRY, encrypt(data)).commit()) {
            throw new IOException("Unable to save the campus pass");
        }
    }

    private String decrypt(String saved) throws GeneralSecurityException, IOException {
        byte[] encrypted = Base64.decode(saved, Base64.NO_WRAP);
        if (encrypted.length <= IV_LENGTH) {
            throw new GeneralSecurityException("Invalid encrypted data");
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, encrypted, 0, IV_LENGTH));
        byte[] plaintext = cipher.doFinal(encrypted, IV_LENGTH, encrypted.length - IV_LENGTH);
        return new String(plaintext, StandardCharsets.UTF_8);
    }

    private String encrypt(JSONObject data) throws GeneralSecurityException, IOException {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key());
        byte[] iv = cipher.getIV();
        byte[] encrypted = cipher.doFinal(data.toString().getBytes(StandardCharsets.UTF_8));
        if (iv.length != IV_LENGTH) {
            throw new GeneralSecurityException("Unexpected IV length");
        }
        byte[] saved = new byte[iv.length + encrypted.length];
        System.arraycopy(iv, 0, saved, 0, iv.length);
        System.arraycopy(encrypted, 0, saved, iv.length, encrypted.length);
        return Base64.encodeToString(saved, Base64.NO_WRAP);
    }

    private SecretKey key() throws GeneralSecurityException, IOException {
        KeyStore keyStore = KeyStore.getInstance("AndroidKeyStore");
        keyStore.load(null);
        if (keyStore.getKey(KEY_ALIAS, null) instanceof SecretKey existing) {
            return existing;
        }
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build());
        return generator.generateKey();
    }
}
