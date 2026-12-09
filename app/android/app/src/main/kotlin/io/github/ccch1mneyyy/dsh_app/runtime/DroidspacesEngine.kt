package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File

/**
 * The Droidspaces CLI contract used by the LXC engine host. The CLI lives at
 * /data/local/Droidspaces/bin/droidspaces (installed by the Droidspaces APK) and needs root:
 * every command runs through `su -c`. The CLI forwards to the root daemon when one is running.
 * See Droidspaces-OSS Documentation/Linux-CLI.md for the command surface.
 */
object DroidspacesEngine {
    const val CLI = "/data/local/Droidspaces/bin/droidspaces"
    const val DEFAULT_CONTAINER = "dsh"

    fun quote(value: String): String {
        require('\u0000' !in value && '\n' !in value && '\r' !in value) { "invalid droidspaces argument" }
        return "'" + value.replace("'", "'\\''") + "'"
    }

    /** Whether the Droidspaces backend is installed on this device. */
    fun installed(cli: String = CLI): Boolean = File(cli).isFile

    /** One root shell command: `su -c '<quoted args joined by spaces>'`. */
    fun suCommand(args: List<String>): String =
        "su -c " + args.joinToString(" ", transform = ::quote)

    fun startArgs(name: String, port: Int): List<String> =
        listOf(CLI, "-n", name, "start", "--port", "$port:$port")

    /** [argv] is the command run inside the container; quote nothing here, the caller passed argv. */
    fun runArgs(name: String, argv: List<String>): List<String> =
        listOf(CLI, "-n", name, "run", "--") + argv

    fun stopArgs(name: String): List<String> = listOf(CLI, "-n", name, "stop")

    fun infoArgs(name: String): List<String> = listOf(CLI, "-n", name, "info", "--json")

    /** `droidspaces info --json` reports the container as running; absent key means not running. */
    fun parseRunning(json: String): Boolean =
        Regex(""""running"\s*:\s*true""").containsMatchIn(json)
}
