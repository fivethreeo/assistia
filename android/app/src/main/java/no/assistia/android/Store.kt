package no.assistia.android

import android.app.Application
import android.util.AtomicFile
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.google.gson.Gson
import com.google.gson.JsonObject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

private data class Reply(val plan: Plan, val revision: Long, val admin: Boolean, val employee: String?, val token: String?)

class Store(app: Application) : AndroidViewModel(app) {
    private val json = Gson()
    private val file = AtomicFile(File(app.filesDir, "demo.json"))
    private val demo = app.assets.open("demo.json").bufferedReader().use { json.fromJson(it, Plan::class.java) }
    private var token: String? = null
    private var revision = 0L
    var plan by mutableStateOf(demo)
        private set
    var online by mutableStateOf(false)
        private set
    var admin by mutableStateOf(false)
        private set
    var employee by mutableStateOf<String?>(null)
        private set
    var person by mutableStateOf<String?>(null)
    var message by mutableStateOf<String?>(null)
    var busy by mutableStateOf(false)
        private set

    init { perform { plan = localPlan() } }

    private suspend fun localPlan() = withContext(Dispatchers.IO) {
        if (file.baseFile.exists()) json.fromJson(String(file.readFully()), Plan::class.java) else demo
    }

    fun toggleAdmin() { if (!online && !busy) admin = !admin }

    private fun perform(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try { block() }
            catch (e: Exception) { message = e.localizedMessage ?: "Kunne ikke fullføre." }
            finally { busy = false }
        }
    }

    private suspend fun post(action: String, vararg fields: Pair<String, Any?>): Reply? = withContext(Dispatchers.IO) {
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
            if (connection.responseCode != 200) {
                val body = connection.errorStream?.bufferedReader()?.use { it.readText() }
                val detail = runCatching { json.fromJson(body, JsonObject::class.java)["error"]?.asString }.getOrNull()
                error(detail ?: "Kunne ikke kontakte turnustjenesten.")
            }
            if (action == "logout") null else connection.inputStream.bufferedReader().use { json.fromJson(it, Reply::class.java) }
        } finally { connection.disconnect() }
    }

    private fun apply(reply: Reply) {
        token = reply.token ?: token
        revision = reply.revision
        online = true
        employee = reply.employee
        admin = reply.admin
        plan = reply.plan
        person = employee ?: person?.takeIf { it in plan.people }
    }

    fun login(name: String, password: String) = perform {
        apply(post("login", "login" to name, "password" to password)!!)
    }

    fun refresh() = perform { if (online) apply(post("load")!!) }

    fun logout() = perform {
        try { post("logout") } finally {
            token = null
            admin = false
            online = false
            employee = null
            person = null
            plan = demo
            plan = localPlan()
        }
    }

    fun save(next: Plan, done: () -> Unit = {}) {
        if (!admin) return
        persist(next.reconcile(), null, done)
    }

    fun propose(request: Change, done: () -> Unit) {
        persist(plan.copy(requests = plan.requests + request), request, done)
    }

    private fun persist(next: Plan, proposal: Change?, done: () -> Unit) = perform {
        if (online) {
            apply(if (proposal == null) post("save", "plan" to next)!! else post("propose", "request" to proposal)!!)
        } else {
            withContext(Dispatchers.IO) {
                val out = file.startWrite()
                try {
                    out.write(json.toJson(next).toByteArray())
                    file.finishWrite(out)
                } catch (e: Exception) {
                    file.failWrite(out)
                    throw e
                }
            }
            plan = next
        }
        done()
    }
}
