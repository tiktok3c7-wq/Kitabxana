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
