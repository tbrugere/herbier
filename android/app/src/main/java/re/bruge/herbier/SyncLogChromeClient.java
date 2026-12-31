package re.bruge.herbier;

import android.util.Log;
import android.webkit.ConsoleMessage;
import com.getcapacitor.Bridge;
import com.getcapacitor.BridgeWebChromeClient;
import com.getcapacitor.Logger;

/**
 * Capacitor's WebView client, plus sync's console lines in logcat when
 * Capacitor's own logging is off (release builds, loggingBehavior "debug").
 * Only the lines of Console_line's Sync and Keepalive scopes ("sync: …",
 * "keepalive: …", documented token-free) are kept, under the tag "Herbier":
 * turning loggingBehavior to "production" instead would also log every
 * plugin call's options and results (sessions, Authorization headers).
 * With Capacitor's logging on (debug builds), its own Capacitor/Console
 * line already carries them: nothing is added.
 */
public class SyncLogChromeClient extends BridgeWebChromeClient {

    static final String TAG = "Herbier";

    public SyncLogChromeClient(Bridge bridge) {
        super(bridge);
    }

    static boolean isSyncLine(String message) {
        return message != null && (message.startsWith("sync: ") || message.startsWith("keepalive: "));
    }

    @Override
    public boolean onConsoleMessage(ConsoleMessage consoleMessage) {
        String message = consoleMessage.message();
        if (!Logger.shouldLog() && isSyncLine(message)) {
            switch (consoleMessage.messageLevel()) {
                case ERROR:
                    Log.e(TAG, message);
                    break;
                case WARNING:
                    Log.w(TAG, message);
                    break;
                default:
                    Log.i(TAG, message);
                    break;
            }
        }
        return super.onConsoleMessage(consoleMessage);
    }
}
