#!/usr/bin/env bash
set -e
D=_apk/app/src/main/java/com/kitabxanam/app
M=$D/MainActivity.java
G=_apk/app/build.gradle
cat > $D/GoogleAuth.java <<'EOF_JAVA'
package com.kitabxanam.app;

import android.app.Activity;
import android.content.Intent;
import android.webkit.WebView;
import com.google.android.gms.auth.api.identity.AuthorizationRequest;
import com.google.android.gms.auth.api.identity.AuthorizationResult;
import com.google.android.gms.auth.api.identity.Identity;
import com.google.android.gms.common.api.Scope;
import java.util.Arrays;
import org.json.JSONObject;

public class GoogleAuth {
    public static final int REQ = 9001;
    private final Activity activity;
    private final WebView web;

    public GoogleAuth(Activity a, WebView w) { activity = a; web = w; }

    /** showUi=false: yalnız əvvəl icazə verilibsə, səssiz token alır */
    public void signIn(boolean showUi) {
        AuthorizationRequest req = AuthorizationRequest.builder()
            .setRequestedScopes(Arrays.asList(
                new Scope("https://www.googleapis.com/auth/drive.file"),
                new Scope("email")))
            .build();
        Identity.getAuthorizationClient(activity).authorize(req)
            .addOnSuccessListener(r -> {
                if (!r.hasResolution()) { send(r.getAccessToken(), ""); return; }
                if (!showUi) return;
                try {
                    activity.startIntentSenderForResult(
                        r.getPendingIntent().getIntentSender(), REQ, null, 0, 0, 0);
                } catch (Exception e) { send("", e.getMessage()); }
            })
            .addOnFailureListener(e -> { if (showUi) send("", e.getMessage()); });
    }

    public void onResult(Intent data) {
        try {
            AuthorizationResult r = Identity.getAuthorizationClient(activity)
                .getAuthorizationResultFromIntent(data);
            send(r.getAccessToken(), "");
        } catch (Exception e) { send("", e.getMessage()); }
    }

    private void send(String token, String err) {
        String js = "window.__onGoogleAuth(" + JSONObject.quote(token == null ? "" : token)
            + ",''," + JSONObject.quote(err == null ? "" : err) + ")";
        web.post(() -> web.evaluateJavascript(js, null));
    }
}
EOF_JAVA
need(){ grep -qF "$2" "$1" || { echo "Tapılmadı: $2"; exit 1; }; }
need $M 'WebView web;'
need $M 'web.addJavascriptInterface(new Bridge(), "Android");'
need $M 'if (rc == REQ_FILE) {'
need $M 'class Bridge {'
need $G 'dependencies {'
sed -i 's/WebView web;/WebView web;\n    GoogleAuth google;/' $M
sed -i 's/web.addJavascriptInterface(new Bridge(), "Android");/google = new GoogleAuth(this, web);\n        &/' $M
sed -i 's/if (rc == REQ_FILE) {/if (rc == GoogleAuth.REQ) { google.onResult(data); return; }\n        &/' $M
sed -i 's/class Bridge {/&\n        @JavascriptInterface public void googleSignIn() { runOnUiThread(() -> google.signIn(true)); }\n        @JavascriptInterface public void googleRefresh() { runOnUiThread(() -> google.signIn(false)); }/' $M
sed -i "s/dependencies {/&\n    implementation 'com.google.android.gms:play-services-auth:21.2.0'\n    implementation platform('org.jetbrains.kotlin:kotlin-bom:1.8.22')/" $G
cat > $D/SyncService.java <<'EOF_SVC'
package com.kitabxanam.app;

import android.app.*;
import android.content.Intent;
import android.os.IBinder;
import android.os.PowerManager;

public class SyncService extends Service {
    private PowerManager.WakeLock lock;
    private static boolean running;
    private static String title = "Kitabxanam", text = "Fayllar sinxronlaşdırılır…";
    private static int percent = -1;

    private static Notification note(android.content.Context c) {
        Notification.Builder b = new Notification.Builder(c, "sync")
            .setContentTitle(title).setContentText(text).setOnlyAlertOnce(true)
            .setSmallIcon(android.R.drawable.stat_sys_upload);
        if (percent >= 0) b.setProgress(100, percent, false);
        return b.build();
    }

    static void update(android.content.Context c, String name, int pct, String speed) {
        title = name;
        percent = pct;
        text = pct + "%" + (speed.isEmpty() ? "" : " • İnternet: " + speed);
        if (running) c.getSystemService(NotificationManager.class).notify(1, note(c));
    }

    @Override
    public int onStartCommand(Intent i, int flags, int id) {
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel("sync", "Sinxronizasiya", NotificationManager.IMPORTANCE_LOW));
        running = true;
        startForeground(1, note(this));
        if (lock == null) {
            lock = getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kitabxanam:sync");
            lock.acquire(60 * 60 * 1000L);
        }
        return START_NOT_STICKY;
    }

    @Override public void onTaskRemoved(Intent i) { stopSelf(); }
    @Override public void onDestroy() { running = false; percent = -1; title = "Kitabxanam"; text = "Fayllar sinxronlaşdırılır…"; if (lock != null && lock.isHeld()) lock.release(); }
    @Override public IBinder onBind(Intent i) { return null; }
}
EOF_SVC
X=_apk/app/src/main/AndroidManifest.xml
need $X '<application'
need $X '</application>'
sed -i 's/<application/<uses-permission android:name="android.permission.FOREGROUND_SERVICE" \/>\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" \/>\n    <uses-permission android:name="android.permission.WAKE_LOCK" \/>\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" \/>\n    &/' $X
sed -i 's/<\/application>/    <service android:name=".SyncService" android:exported="false" android:foregroundServiceType="dataSync" \/>\n    &/' $X
sed -i 's/class Bridge {/&\n        @JavascriptInterface public void syncStart() { try { startForegroundService(new Intent(MainActivity.this, SyncService.class)); } catch (Exception e) { } }\n        @JavascriptInterface public void syncStop() { stopService(new Intent(MainActivity.this, SyncService.class)); }/' $M
sed -i 's/google = new GoogleAuth(this, web);/&\n        if (android.os.Build.VERSION.SDK_INT >= 33) requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 5);/' $M
cat > $D/NativeStore.java <<'EOF_NS'
package com.kitabxanam.app;

import android.content.Context;
import android.util.AtomicFile;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import java.io.*;
import java.nio.charset.StandardCharsets;

public class NativeStore {
    private final Context c;
    public NativeStore(Context c) { this.c = c; }

    static File file(Context c, String id) {
        File d = new File(c.getFilesDir(), "media");
        d.mkdirs();
        return new File(d, id.replaceAll("[^A-Za-z0-9_-]", "_"));
    }
    private File tmp(String id) { return new File(file(c, id).getPath() + ".tmp"); }

    @JavascriptInterface public double free() { return c.getFilesDir().getUsableSpace(); }
    @JavascriptInterface public double size(String id) { File f = file(c, id); return f.exists() ? f.length() : -1; }
    @JavascriptInterface public boolean begin(String id) { tmp(id).delete(); try { return tmp(id).createNewFile(); } catch (Exception e) { return false; } }
    @JavascriptInterface public boolean append(String id, String b64) {
        try (FileOutputStream o = new FileOutputStream(tmp(id), true)) { o.write(Base64.decode(b64, Base64.DEFAULT)); return true; }
        catch (Exception e) { return false; }
    }
    @JavascriptInterface public boolean end(String id, String size) {
        File t = tmp(id);
        return t.length() == Long.parseLong(size) && t.renameTo(file(c, id));
    }
    @JavascriptInterface public double part(String id) { File t = tmp(id); return t.exists() ? t.length() : -1; }
    @JavascriptInterface public boolean commit(String id, String from) { return file(c, from).renameTo(file(c, id)); }
    @JavascriptInterface public void remove(String id) { file(c, id).delete(); tmp(id).delete(); }

    private AtomicFile db() { return new AtomicFile(new File(c.getFilesDir(), "db.json")); }
    @JavascriptInterface public String readDb() {
        try { return new String(db().readFully(), StandardCharsets.UTF_8); } catch (Exception e) { return ""; }
    }
    @JavascriptInterface public boolean writeDb(String json) {
        AtomicFile f = db(); FileOutputStream o = null;
        try { o = f.startWrite(); o.write(json.getBytes(StandardCharsets.UTF_8)); f.finishWrite(o); return true; }
        catch (Exception e) { if (o != null) f.failWrite(o); return false; }
    }
}
EOF_NS
need $M 'if (HOST.equals(u.getHost())) {'
sed -i 's/web.addJavascriptInterface(new Bridge(), "Android");/&\n        web.addJavascriptInterface(new NativeStore(this), "Store");/' $M
sed -i 's/if (HOST.equals(u.getHost())) {$/&\n                    if (u.getPath() != null \&\& u.getPath().startsWith("\/fs\/")) { try { return new WebResourceResponse(u.getQueryParameter("t"), null, new java.io.FileInputStream(NativeStore.file(MainActivity.this, u.getPath().substring(4)))); } catch (Exception e) { } }/' $M
sed -i 's/<application/<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" \/>\n    &/' $X
sed -i 's/class Bridge {/&\n        @JavascriptInterface public void syncProgress(String n, int p, String v) { SyncService.update(MainActivity.this, n, p, v); }/' $M
cat > $D/VideoZip.java <<'EOF_VZ'
package com.kitabxanam.app;

import android.app.Activity;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.webkit.JavascriptInterface;
import androidx.media3.common.Effect;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.effect.Presentation;
import androidx.media3.transformer.*;
import java.util.Collections;

public class VideoZip {
    private final Activity a;
    private final Handler h = new Handler(Looper.getMainLooper());
    private Transformer t;
    private volatile String state = "p:0";

    public VideoZip(Activity a) { this.a = a; }

    @JavascriptInterface public String state() { return state; }

    @JavascriptInterface public void cancel() { h.post(() -> { if (t != null) t.cancel(); t = null; }); }

    @JavascriptInterface public void start(String id, int level) {
        state = "p:0";
        h.post(() -> {
            try {
                if (t != null) t.cancel();
                String in = NativeStore.file(a, id).getPath();
                MediaMetadataRetriever r = new MediaMetadataRetriever();
                r.setDataSource(in);
                int w = Integer.parseInt(r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH));
                int ht = Integer.parseInt(r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT));
                String rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION);
                r.release();
                if ("90".equals(rot) || "270".equals(rot)) { int x = w; w = ht; ht = x; }
                int target = new int[]{1080, 720, 480}[level];
                int shortSide = Math.min(w, ht);
                int outH = shortSide > target ? (ht * target / shortSide) / 2 * 2 : ht;
                VideoEncoderSettings v = new VideoEncoderSettings.Builder()
                    .setBitrate(new int[]{4000000, 2000000, 1000000}[level]).build();
                t = new Transformer.Builder(a)
                    .setVideoMimeType(MimeTypes.VIDEO_H264)
                    .setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .setEncoderFactory(new DefaultEncoderFactory.Builder(a).setRequestedVideoEncoderSettings(v).build())
                    .addListener(new Transformer.Listener() {
                        @Override public void onCompleted(Composition c, ExportResult res) { state = "done"; t = null; }
                        @Override public void onError(Composition c, ExportResult res, ExportException e) { state = "err:" + e.getMessage(); t = null; }
                    })
                    .build();
                EditedMediaItem item = new EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(new java.io.File(in))))
                    .setEffects(new Effects(Collections.emptyList(),
                        Collections.<Effect>singletonList(Presentation.createForHeight(outH))))
                    .build();
                t.start(item, NativeStore.file(a, id + "_zip").getPath());
                poll();
            } catch (Exception e) { state = "err:" + e.getMessage(); }
        });
    }

    private void poll() {
        h.postDelayed(() -> {
            if (t == null) return;
            ProgressHolder p = new ProgressHolder();
            if (t.getProgress(p) == Transformer.PROGRESS_STATE_AVAILABLE) state = "p:" + p.progress;
            poll();
        }, 500);
    }
}
EOF_VZ
sed -i 's/web.addJavascriptInterface(new Bridge(), "Android");/&\n        web.addJavascriptInterface(new VideoZip(this), "Zip");/' $M
sed -i "s/dependencies {/&\n    implementation 'androidx.media3:media3-transformer:1.4.1'\n    implementation 'androidx.media3:media3-effect:1.4.1'\n    implementation 'androidx.media3:media3-common:1.4.1'/" $G
