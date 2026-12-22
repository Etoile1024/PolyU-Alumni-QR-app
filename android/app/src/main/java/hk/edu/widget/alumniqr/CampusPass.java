package hk.edu.widget.alumniqr;

import android.graphics.Bitmap;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.WriterException;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel;

import org.json.JSONException;
import org.json.JSONObject;

import java.time.LocalDate;
import java.time.ZoneId;
import java.util.EnumMap;

record CampusPass(String alumniId, LocalDate date, String value) {
    static final ZoneId CAMPUS_TIME = ZoneId.of("Asia/Hong_Kong");

    CampusPass {
        if (alumniId.trim().isEmpty() || alumniId.length() > 64
                || value.trim().isEmpty() || value.length() > 512) {
            throw new IllegalArgumentException("Invalid campus pass");
        }
    }

    static LocalDate today() {
        return LocalDate.now(CAMPUS_TIME);
    }

    static CampusPass fromResponse(JSONObject json) throws JSONException {
        return new CampusPass(
                stringField(json, "alumniId"),
                LocalDate.parse(stringField(json, "accessDate")),
                stringField(json, "qrCode"));
    }

    private static String stringField(JSONObject json, String name) throws JSONException {
        if (json.get(name) instanceof String value) {
            return value;
        }
        throw new JSONException("Unexpected campus pass field");
    }

    boolean isCurrent() {
        return date.equals(today());
    }

    Bitmap bitmap() {
        var hints = new EnumMap<EncodeHintType, Object>(EncodeHintType.class);
        hints.put(EncodeHintType.MARGIN, 4);
        hints.put(EncodeHintType.ERROR_CORRECTION, ErrorCorrectionLevel.M);
        hints.put(EncodeHintType.CHARACTER_SET, "UTF-8");
        BitMatrix modules;
        try {
            modules = new QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, 240, 240, hints);
        } catch (WriterException error) {
            return null;
        }
        int width = modules.getWidth();
        int height = modules.getHeight();
        int[] pixels = new int[width * height];
        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                pixels[y * width + x] = modules.get(x, y) ? 0xff000000 : 0xffffffff;
            }
        }
        return Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888);
    }
}
