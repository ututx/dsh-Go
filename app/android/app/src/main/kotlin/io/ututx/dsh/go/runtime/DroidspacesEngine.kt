package io.ututx.dsh.go.runtime

import android.content.Context
import android.content.pm.PackageManager
import java.io.File

/**
 * The Droidspaces CLI contract used by the LXC engine host. The CLI lives at
 * /data/local/Droidspaces/bin/droidspaces (installed by the Droidspaces APK) and needs root:
 * every command runs through `su -c`. The CLI forwards to the root daemon when one is running.
 * See Droidspaces-OSS Documentation/Linux-CLI.md for the command surface.
 */
object DroidspacesEngine {
    const val CLI = "/data/local/Droidspaces/bin/droidspaces"
    const val PACKAGE = "com.droidspaces.app"
    const val DEFAULT_CONTAINER = "dsh"
    const val WORKSPACE = "/data/local/Droidspaces"

    fun quote(value: String): String {
        require('\u0000' !in value && '\n' !in value && '\r' !in value) { "invalid droidspaces argument" }
        return "'" + value.replace("'", "'\\''") + "'"
    }

    /**
     * Whether the Droidspaces backend is installed on this device. The CLI stat can fail when
     * the backend directory is root-only readable, so the app's presence is the fallback:
     * its first-run setup installs the backend, and a missing backend fails loudly at launch.
     */
    fun installed(context: Context): Boolean =
        File(CLI).isFile || runCatching {
            context.packageManager.getPackageInfo(PACKAGE, 0)
            true
        }.getOrDefault(false)

    /** Names of the containers already set up in the workspace. The app's own
     * file read cannot see the root-only workspace, so the root shell lists it. */
    fun listContainers(workspace: String = WORKSPACE): List<String> = runCatching {
        val path = quote(File(workspace, "Containers").absolutePath)
        val p = ProcessBuilder("su", "-c", "ls $path").redirectErrorStream(true).start()
        val text = p.inputStream.bufferedReader().readText()
        p.waitFor()
        text.lineSequence().filter { it.isNotBlank() }.toList()
    }.getOrDefault(emptyList())

    /** One root shell command: `su -c '<quoted args joined by spaces>'`. */
    fun suCommand(args: List<String>): String =
        "su -c " + args.joinToString(" ", transform = ::quote)

    /** Boots a stopped container. No `--port` publish: the container shares the host network. */
    fun startArgs(name: String): List<String> = listOf(CLI, "-n", name, "start")

    /** [argv] is the command run inside the container; quote nothing here, the caller passed argv. */
    fun runArgs(name: String, argv: List<String>): List<String> =
        listOf(CLI, "-n", name, "run", "--") + argv

    fun stopArgs(name: String): List<String> = listOf(CLI, "-n", name, "stop")

    fun infoArgs(name: String): List<String> = listOf(CLI, "-n", name, "info", "--json")

    /** `droidspaces info --json` reports the container as running; absent key means not running. */
    fun parseRunning(json: String): Boolean =
        Regex(""""running"\s*:\s*true""").containsMatchIn(json)

    /** The container's own running flag; null when the root shell could not answer, so a denied
     *  query never reads as "stopped". A stopped container answers with a "not running" error
     *  instead of JSON, and that message is a definite false. */
    fun containerRunning(name: String): Boolean? = runCatching {
        val p = ProcessBuilder("su", "-c", infoArgs(name).joinToString(" ", transform = ::quote))
            .redirectErrorStream(true).start()
        val text = p.inputStream.bufferedReader().readText()
        val code = p.waitFor()
        when {
            text.contains("\"running\"") -> parseRunning(text)
            text.contains("not running") -> false
            code == 0 -> false
            else -> null
        }
    }.getOrNull()

    /** Boots a stopped container; false when the workspace refuses it (missing or invalid). */
    fun startContainer(name: String): String? = runCatching {
        val p = ProcessBuilder("su", "-c", startArgs(name).joinToString(" ", transform = ::quote))
            .redirectErrorStream(true).start()
        val text = p.inputStream.bufferedReader().readText()
        if (p.waitFor() == 0) text else text.ifEmpty { "droidspaces start exited non-zero" }
    }.getOrElse { "droidspaces start failed: ${it.message}" }

    /** `droidspaces -n <name> stop` for a container this app session did not start. */
    fun stopContainer(name: String): Boolean = runCatching {
        val p = ProcessBuilder("su", "-c", stopArgs(name).joinToString(" ", transform = ::quote))
            .redirectErrorStream(true).start()
        p.inputStream.bufferedReader().readText()
        p.waitFor() == 0
    }.getOrDefault(false)
}
