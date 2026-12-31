package no.assistia.android

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.google.gson.Gson
import com.google.gson.JsonObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

data class SwapPick(val day: Int, val id: String)

data class Edit(
    val kind: String, val id: String? = null, val day: Int? = null, val shifts: List<Shift>? = null,
    val draft: Rotation? = null, val all: Boolean? = null, val keep: Boolean? = null, val approve: Boolean? = null,
    val original: String? = null, val name: String? = null, val code: String? = null,
    val night: Boolean? = null, val delete: Boolean? = null, val official: Boolean? = null, val color: Int? = null,
    val start: Int? = null, val end: Int? = null,
    val recipient: String? = null, val picks: List<SwapPick>? = null
)

private data class Reply(val plan: Plan, val revision: Long, val admin: Boolean, val employee: String?, val token: String?)
private class SessionExpired : Exception("Logg inn på nytt.")

class Store(app: Application) : AndroidViewModel(app) {
    private val json = Gson()
    private var token: String? = null
    private var revision = 0L
    var editors by mutableIntStateOf(0)
    var syncPaused by mutableStateOf(false)
        private set
    private var snapshot by mutableStateOf<Plan?>(null)
    val online get() = snapshot != null
    val plan get() = checkNotNull(snapshot)
    var admin by mutableStateOf(false)
        private set
    var employee by mutableStateOf<String?>(null)
        private set
    var person by mutableStateOf<String?>(null)
    var message by mutableStateOf<String?>(null)
    var invitation by mutableStateOf<String?>(null)
    var busy by mutableStateOf(false)
        private set

    private fun perform(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try { block() }
            catch (e: Exception) { message = e.localizedMessage ?: "Kunne ikke fullføre." }
            finally { busy = false }
        }
    }

    private suspend fun send(action: String, vararg fields: Pair<String, Any?>): String =
        request(action, *fields).decodeToString()

    fun exportPDF(uri: Uri, week: Int, official: Boolean) = perform {
        val data = request("pdf", "week" to week, "official" to official)
        check(data.size >= 5 && data.decodeToString(0, 5) == "%PDF-") { "Kunne ikke lage PDF." }
        withContext(Dispatchers.IO) {
            val output = getApplication<Application>().contentResolver.openOutputStream(uri)
            checkNotNull(output) { "Kunne ikke lagre PDF." }.use { it.write(data) }
        }
    }

    private suspend fun request(action: String, vararg fields: Pair<String, Any?>): ByteArray = withContext(Dispatchers.IO) {
        val connection = URL("https://webeasy.cavabonga.no/assistia/").openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.requestMethod = "POST"
            connection.connectTimeout = 15000
            connection.readTimeout = 20000
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            val data = mapOf("action" to action, "token" to token, "revision" to revision) + fields
            connection.outputStream.use { it.write(json.toJson(data).toByteArray()) }
            if (connection.responseCode == 401 && action == "changes") throw SessionExpired()
            if (connection.responseCode != 200) {
                val body = connection.errorStream?.bufferedReader()?.use { it.readText() }
                val detail = runCatching { json.fromJson(body, JsonObject::class.java)["error"]?.asString }.getOrNull()
                error(detail ?: "Kunne ikke kontakte turnustjenesten.")
            }
            connection.inputStream.use { it.readBytes() }
        } finally { connection.disconnect() }
    }

    private suspend fun post(action: String, vararg fields: Pair<String, Any?>): Reply =
        json.fromJson(send(action, *fields), Reply::class.java)

    private fun apply(reply: Reply) {
        syncPaused = false
        token = reply.token ?: token
        revision = reply.revision
        employee = reply.employee
        admin = reply.admin
        snapshot = reply.plan
        person = person?.takeIf { it in plan.people } ?: employee
    }

    suspend fun poll() {
        if (!online || busy || editors > 0) return
        val previous = revision
        val session = token
        try {
            val data = send("changes")
            if (busy || editors > 0 || token != session || revision != previous) return
            if (!json.fromJson(data, JsonObject::class.java).has("unchanged")) {
                apply(json.fromJson(data, Reply::class.java))
            }
            syncPaused = false
        } catch (cancel: kotlinx.coroutines.CancellationException) {
            throw cancel
        } catch (expired: SessionExpired) {
            if (token == session && !busy && editors == 0) {
                clearSession()
                message = expired.message
            }
        } catch (_: Exception) {
            if (token == session) syncPaused = true
        }
    }

    fun login(name: String, password: String, code: String? = null, done: () -> Unit = {}) = perform {
        check(!online)
        val result = post(if (code == null) "login" else "register", "login" to name, "password" to password, "invite" to code)
        person = null
        apply(result)
        invitation = null
        done()
    }

    fun invite(name: String, revoke: Boolean, done: (String?) -> Unit) = perform {
        check(online && admin)
        val result = send(if (revoke) "revoke" else "invite", "employee" to name)
        done(json.fromJson(result, JsonObject::class.java)["link"]?.asString)
    }

    fun changePassword(current: String, next: String, done: () -> Unit) = perform {
        check(online)
        send("password", "password" to current, "newPassword" to next)
        done()
        message = "Passordet er endret."
    }

    fun refresh() = perform { if (online) apply(post("load")) }

    private fun clearSession() {
        token = null
        admin = false
        snapshot = null
        syncPaused = false
        employee = null
        person = null
    }

    fun logout() = perform {
        try { send("logout") } finally { clearSession() }
    }

    fun save(change: Edit, done: () -> Unit = {}) = perform {
        val swap = change.kind == "swap" || change.kind == "answerSwap" || change.kind == "reassign"
        check(online && (admin || swap))
        apply(post(if (swap) "swap" else "change", "change" to change))
        done()
    }

    fun propose(request: Change, revising: Boolean, done: () -> Unit) = perform {
        check(online)
        val action = when {
            revising -> "revise"
            admin -> "internal"
            else -> "propose"
        }
        apply(post(action, "request" to request))
        done()
    }
}
