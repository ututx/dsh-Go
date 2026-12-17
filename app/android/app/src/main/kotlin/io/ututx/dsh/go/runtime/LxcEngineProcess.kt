package io.ututx.dsh.go.runtime

import android.content.Context
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.net.Socket
import kotlin.concurrent.thread

/**
 * The engine as a Droidspaces container process: `droidspaces -n <name> run -- <cmd>`
 * under a root shell. The container owns the engine process; the app's pipe is only the
 * CLI's stdout, so exit detection and log pumping mirror [DshProcess] without process
 * ownership bookkeeping.
 */
class LxcEngineProcess(
    private val context: Context,
    private val onLog: (line: String, stream: String, storageLine: String) -> Unit,
    private val onReady: (baseUrl: String, token: String) -> Unit,
    private val onExit: (code: Int, expected: Boolean) -> Unit,
    private val cli: String,
    private val container: String,
    private val port: Int,
    private val runCommand: List<String>,
    private val credentialsSource: String? = null,
    private val overlaySource: String? = null,
    private val containerDir: String? = null,
) {
    private val redactor = LogRedactor()
    @Volatile private var process: Process? = null
    /** The port dsh actually bound, read from its "dsh web:" URL (--port 0 lets dsh pick). */
    @Volatile private var detectedPort: Int? = null
    @Volatile private var readyReported = false
    @Volatile private var stopping = false

    val isAlive: Boolean get() = process?.isAlive == true

    fun start() {
        check(process == null) { "already started" }
        // The container name may contain spaces; a root shell re-splits
        // quoted args, so the whole run command goes through a script file
        // the su call only needs to point `sh` at. Quoting is safe here:
        // /system/bin/sh parses the quoted words itself.
        val script = File(context.cacheDir, "lxc-run.sh")
        // Shell variables the script reads (nulls become empty, the script checks).
        val overlaySrcLine = overlaySource?.let { "overlay_src=" + DroidspacesEngine.quote(it) + "\n" } ?: ""
        val containerDirLine = containerDir?.let { "container_dir=" + DroidspacesEngine.quote(it) + "\n" } ?: ""
        script.writeText(
            "#!/system/bin/sh\n" + overlaySrcLine + containerDirLine +
                // A container outlives failed runs: their dsh can still hold the
                // port, so clear them before this run. Pkill inside is a plain
                // process command, not the container stop/start.
                "pkill -f 'dsh web' 2>/dev/null; pkill -f '/usr/local/bin/dsh' 2>/dev/null\n" +
                // Phone control must live inside the container: the host engine's
                // overlay file is copied into the container's .dsh, so dsh's
                // --patch flag finds it there instead of dying at boot.
                "if [ -n \"\$overlay_src\" ] && [ -s \"\$overlay_src\" ]; then\n" +
                "  c_dir=\"\$container_dir\"\n" +
                "  c_r=\$(find \"\$c_dir\" -maxdepth 8 -name .dsh -type d 2>/dev/null | head -n 1)\n" +
                "  if [ -z \"\$c_r\" ]; then\n" +
                "    echo \"[dsh-app] lxc overlay: container .dsh not found, skipped\"\n" +
                "  else\n" +
                "    mkdir -p \"\$c_r/etc/dsh-app\" 2>/dev/null\n" +
                "    if cp \"\$overlay_src\" \"\$c_r/etc/dsh-app/dsh-web.patch.yml\" 2>/dev/null; then\n" +
                "      echo \"[dsh-app] lxc overlay: copied into the container\"\n" +
                "    else\n" +
                "      echo \"[dsh-app] lxc overlay: copy failed\"\n" +
                "    fi\n" +
                "  fi\n" +
                "fi\n" +
                credentialsSync() + "exec " +
                DroidspacesEngine.runArgs(container, runCommand).joinToString(" ", transform = DroidspacesEngine::quote),
        )
        script.setExecutable(true)
        val command = "su -c /system/bin/sh ${script.absolutePath}"
        onLog("[dsh-app] lxc engine: $command", "system", command)
        process = ProcessBuilder(listOf("su", "-c", command))
            .directory(context.filesDir)
            .redirectErrorStream(false)
            .start()
        pump(process!!.inputStream, "stdout")
        pump(process!!.errorStream, "stderr")
        thread(name = "dsh-lxc-watch", isDaemon = true) {
            val code = process!!.waitFor()
            if (!stopping) onExit(code, false)
        }
    }

    /** Ends the run pipe; the container itself keeps running until [stopContainer]. */
    fun stop() {
        stopping = true
        runCatching { process?.destroy() }
    }

    /** `droidspaces -n <name> stop`: the full teardown for an engine stop. */
    fun stopContainer() {
        stopping = true
        runCatching {
            val script = File(context.cacheDir, "lxc-stop.sh")
            script.writeText(
                "#!/system/bin/sh\nexec " + DroidspacesEngine.stopArgs(container).joinToString(" "),
            )
            script.setExecutable(true)
            val output = ProcessBuilder(listOf("su", "-c", "/system/bin/sh ${script.absolutePath}"))
                .start().inputStream.bufferedReader().use { it.readText() }
            onLog("[dsh-app] lxc engine: container stopped", "system", output)
        }
        runCatching { process?.destroy() }
    }

    /**
     * The DeepSeek account grant lives in the host engine's `.credentials.yaml`; the container's
     * dsh reads its own copy, which starts empty and answers account calls with 403. Before the
     * run, copy the grant across when the container holds no account grant of its own — a sign-in
     * made inside the container then wins and is never overwritten. Runs in the same root shell as
     * the launch; reports only outcomes, never file contents.
     */
    private fun credentialsSync(): String {
        val source = credentialsSource ?: return ""
        val src = DroidspacesEngine.quote(source)
        val dir = DroidspacesEngine.quote("${DroidspacesEngine.WORKSPACE}/Containers/$container")
        return listOf(
            "if [ -s $src ] && grep -q 'deepseek-account-platform/default' $src; then",
            "  c=\$(find $dir -maxdepth 6 -name .dsh -type d 2>/dev/null | head -n 1)",
            "  if [ -z \"\$c\" ]; then",
            "    echo \"[dsh-app] lxc credentials: container has no .dsh yet, skipped\"",
            "  elif [ -f \"\$c/.credentials.yaml\" ] && grep -q 'deepseek-account-platform/default' \"\$c/.credentials.yaml\"; then",
            "    echo \"[dsh-app] lxc credentials: container already holds an account grant, kept\"",
            "  elif cp $src \"\$c/.credentials.yaml\" && chmod 600 \"\$c/.credentials.yaml\"; then",
            "    echo \"[dsh-app] lxc credentials: account grant copied into the container\"",
            "  else",
            "    echo \"[dsh-app] lxc credentials: copy failed\"",
            "  fi",
            "fi",
        ).joinToString("\n") + "\n"
    }

    private fun pump(stream: java.io.InputStream, streamName: String) = thread(name = "dsh-lxc-$streamName", isDaemon = true) {
        try {
            BufferedReader(InputStreamReader(stream)).useLines { lines ->
                lines.forEach { line ->
                    onLog(line, streamName, redactor.line(line))
                    if (!readyReported) detectToken(line)
                }
            }
        } catch (_: Exception) {
        }
    }

    private fun detectToken(line: String) {
        if (readyReported || stopping) return
        val match = TOKEN_URL.find(line) ?: return
        val token = TOKEN_PARAM.find(match.value)?.groupValues?.get(1) ?: return
        readyReported = true
        val reported = Regex("""127\.0\.0\.1:(\d+)""").find(match.value)?.groupValues?.get(1)
        if (reported != null) detectedPort = reported.toInt()
        val base = "http://127.0.0.1:${detectedPort ?: port}"
        thread(name = "dsh-lxc-ready", isDaemon = true) {
            val deadline = System.currentTimeMillis() + 90_000
            var delayMs = 20L
            while (System.currentTimeMillis() < deadline && !stopping && isAlive) {
                if (canConnect()) {
                    onReady(base, token)
                    return@thread
                }
                Thread.sleep(delayMs)
                delayMs = when {
                    delayMs < 50L -> 50L
                    delayMs < 100L -> 100L
                    else -> 250L
                }
            }
            if (!stopping && isAlive) onLog("[dsh-app] lxc engine: token seen but port $port never accepted connections", "system", "")
        }
    }

    private fun canConnect(): Boolean = runCatching {
        Socket("127.0.0.1", detectedPort ?: port).use { it.soTimeout = 1000; true }
    }.isSuccess

    companion object {
        private val TOKEN_URL = Regex("""https?://[^\s'"]*[?&#]token=[A-Za-z0-9._~%-]+""")
        private val TOKEN_PARAM = Regex("""[?&#]token=([A-Za-z0-9._~%-]+)""")
    }
}
