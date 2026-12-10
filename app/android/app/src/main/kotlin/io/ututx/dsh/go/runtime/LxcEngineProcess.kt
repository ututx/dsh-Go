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
) {
    private val redactor = LogRedactor()
    @Volatile private var process: Process? = null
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
        script.writeText(
            "#!/system/bin/sh\nexec " +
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
        val base = "http://127.0.0.1:$port"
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
        Socket("127.0.0.1", port).use { it.soTimeout = 1000; true }
    }.isSuccess

    companion object {
        private val TOKEN_URL = Regex("""https?://[^\s'"]*[?&#]token=[A-Za-z0-9._~%-]+""")
        private val TOKEN_PARAM = Regex("""[?&#]token=([A-Za-z0-9._~%-]+)""")
    }
}
