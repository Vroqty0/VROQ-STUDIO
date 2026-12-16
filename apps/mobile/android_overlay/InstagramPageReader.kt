package com.vroq.vroq_mobile

import android.annotation.SuppressLint
import android.app.Activity
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONArray
import org.json.JSONObject

/**
 * Opens one public Instagram page in an off-screen WebView (the phone's own
 * browser engine, no account) and hands its data scripts to Dart, where
 * instagram_download.dart finds the video. Main thread only.
 *
 * The answer is {url, scripts, videos, problem}; problem is "login",
 * "blocked" or "unavailable" when the site said so. Navigation never leaves
 * instagram.com, and nothing is exposed to the page.
 */
class InstagramPageReader(private val activity: Activity) {
    companion object {
        private const val POLL_MS = 500L
        private const val TIMEOUT_MS = 25_000L

        /** How long a fully loaded page may still add its data. */
        private const val SETTLE_MS = 5_000L

        fun isInstagramPage(uri: Uri): Boolean {
            val host = uri.host?.lowercase() ?: return false
            return uri.scheme == "https" && (host == "instagram.com" || host.endsWith(".instagram.com"))
        }

        /** Same list as isInstagramMediaUrl in instagram_download.dart. */
        fun isInstagramMedia(uri: Uri): Boolean {
            val host = uri.host?.lowercase() ?: return false
            return uri.scheme == "https" && (host.endsWith(".cdninstagram.com") || host.endsWith(".fbcdn.net"))
        }

        /**
         * Collects the scripts that describe media. The site may remove a
         * script once it has run, so when none is left the page's own
         * source is read again and searched (ready by a later poll).
         */
        private val COLLECT = """
            (function () {
              var want = /video_versions|carousel_media|image_versions2|xig_polaris_media|contextJSON/;
              var scripts = [], size = 0;
              function take(t) {
                if (t && want.test(t) && size + t.length < 8000000) { scripts.push(t); size += t.length; }
              }
              var tags = document.getElementsByTagName('script');
              for (var i = 0; i < tags.length; i++) take(tags[i].textContent);
              if (!scripts.length && document.readyState === 'complete') {
                if (window.__vroqSource === undefined) {
                  window.__vroqSource = '';
                  fetch(location.href, { credentials: 'same-origin' })
                    .then(function (r) { return r.text(); })
                    .then(function (t) { window.__vroqSource = t; })
                    .catch(function () {});
                } else {
                  var re = /<script\b[^>]*>([\s\S]*?)<\/script>/g, m;
                  while ((m = re.exec(window.__vroqSource))) take(m[1]);
                }
              }
              var videos = [], players = document.getElementsByTagName('video');
              for (var j = 0; j < players.length; j++) {
                var src = players[j].currentSrc || players[j].src || '';
                if (src.indexOf('https://') === 0) videos.push(src);
              }
              return { url: location.href, path: location.pathname,
                       ready: document.readyState, scripts: scripts, videos: videos };
            })()
        """.trimIndent()
    }

    private val main = Handler(Looper.getMainLooper())
    private var current: Session? = null

    fun read(url: String, onPage: (Map<String, Any?>) -> Unit, onError: (String, String) -> Unit) {
        require(isInstagramPage(Uri.parse(url))) { "Not an Instagram page" }
        cancel()
        current = Session(url, onPage, onError).also { it.start() }
    }

    fun cancel() {
        current?.fail("cancelled", "Cancelled")
    }

    private inner class Session(
        private val url: String,
        private val onPage: (Map<String, Any?>) -> Unit,
        private val onError: (String, String) -> Unit,
    ) {
        private var web: WebView? = null
        private var done = false
        private var started = false
        private val startedAt = SystemClock.elapsedRealtime()
        private var completeAt = 0L
        private val poll = Runnable { collect() }

        @SuppressLint("SetJavaScriptEnabled")
        fun start() {
            val w = try {
                WebView(activity)
            } catch (e: Exception) { // WebView missing or being updated
                main.post { fail("extract", e.message ?: "WebView is not available") }
                return
            }
            web = w
            w.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                blockNetworkImage = true
                mediaPlaybackRequiresUserGesture = true
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            }
            w.webViewClient = client
            // Never attached to a window; give the page a phone-sized layout.
            w.measure(
                View.MeasureSpec.makeMeasureSpec(1080, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(1920, View.MeasureSpec.EXACTLY),
            )
            w.layout(0, 0, 1080, 1920)
            w.loadUrl(url)
            main.postDelayed(poll, POLL_MS)
        }

        private val client = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !isInstagramPage(request.url) // also stops intent:// and instagram://

            override fun onPageCommitVisible(view: WebView, url: String?) {
                started = true
            }

            override fun onPageFinished(view: WebView, url: String?) {
                started = true
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) later { fail("network", error.description?.toString() ?: "Network error") }
            }

            override fun onReceivedHttpError(
                view: WebView,
                request: WebResourceRequest,
                response: WebResourceResponse,
            ) {
                if (!request.isForMainFrame) return
                val problem = when (response.statusCode) {
                    404, 410 -> "unavailable"
                    401, 403, 429 -> "blocked"
                    else -> return
                }
                later { finish(request.url.toString(), emptyList(), emptyList(), problem) }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                later { fail("extract", "The page crashed") }
                return true // otherwise Android closes the whole app
            }
        }

        /** The WebView must not be destroyed inside its own callback. */
        private fun later(body: () -> Unit) {
            main.post(body)
        }

        private fun collect() {
            val w = web ?: return
            if (done) return
            if (SystemClock.elapsedRealtime() - startedAt > TIMEOUT_MS + POLL_MS) {
                // Also covers a page that never answers evaluateJavascript.
                fail("network", "Timed out")
                return
            }
            main.postDelayed(poll, POLL_MS)
            if (started) w.evaluateJavascript(COLLECT) { answer -> later { inspect(answer) } }
        }

        private fun inspect(answer: String?) {
            if (done || answer == null || answer == "null") return
            val page = try {
                JSONObject(answer)
            } catch (e: Exception) {
                return
            }
            val address = page.optString("url")
            if (!isInstagramPage(Uri.parse(address))) return
            val path = page.optString("path")
            if (path == "/" || path.startsWith("/accounts/login") || path.startsWith("/challenge")) {
                finish(address, emptyList(), emptyList(), "login")
                return
            }
            val scripts = strings(page.optJSONArray("scripts"))
            val videos = strings(page.optJSONArray("videos"))
            val now = SystemClock.elapsedRealtime()
            val ready = page.optString("ready")
            if (ready == "complete" && completeAt == 0L) completeAt = now
            val settled = completeAt > 0 && now - completeAt > SETTLE_MS
            if ((ready != "loading" && scripts.isNotEmpty()) || settled || now - startedAt > TIMEOUT_MS) {
                finish(address, scripts, videos, null)
            }
        }

        private fun strings(a: JSONArray?): List<String> =
            if (a == null) emptyList() else List(a.length()) { a.optString(it) }

        private fun finish(address: String, scripts: List<String>, videos: List<String>, problem: String?) = end {
            onPage(mapOf("url" to address, "scripts" to scripts, "videos" to videos, "problem" to problem))
        }

        fun fail(code: String, message: String) = end { onError(code, message) }

        private fun end(body: () -> Unit) {
            if (done) return
            done = true
            main.removeCallbacks(poll)
            if (current === this) current = null
            web?.let {
                it.stopLoading()
                it.destroy()
            }
            web = null
            body()
        }
    }
}
