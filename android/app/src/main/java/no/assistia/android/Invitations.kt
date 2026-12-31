package no.assistia.android

import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.activity.compose.LocalActivity
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.fragment.app.FragmentActivity
import org.json.JSONArray
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private val invitePattern = Regex("""https://webeasy\.cavabonga\.no/assistia/invite#([a-f0-9]{64})""")
fun inviteCode(link: String) = invitePattern.matchEntire(link.trim())?.groupValues?.get(1)

@Composable
fun InviteEmployee(store: Store) {
    val context = LocalContext.current
    var person by remember { mutableStateOf<String?>(null) }
    var link by remember(person) { mutableStateOf<String?>(null) }
    Choice(person ?: "Inviter medarbeider", store.plan.people) { person = store.plan.people[it] }
    person?.let { selected ->
        Text("Kun for $selected. Én bruk innen sju dager. En ny lenke erstatter den forrige.")
        Button(enabled = !store.busy, onClick = {
            link = null
            store.invite(selected, false) { link = it }
        }) { Text("Opprett invitasjonslenke") }
        link?.let { url ->
            Button(onClick = {
                val share = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
                context.startActivity(Intent.createChooser(share, "Del med $selected"))
            }) { Text("Del lenke") }
        }
        TextButton(enabled = !store.busy, onClick = {
            store.invite(selected, true) {
                link = null
                store.message = "Ingen aktiv lenke."
            }
        }) { Text("Trekk tilbake lenke") }
    }
}

@Composable
fun SignIn(store: Store, invitation: String? = null) {
    val activity = LocalActivity.current as FragmentActivity
    val vault = remember { BiometricLogin(activity) }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var repeated by remember { mutableStateOf("") }
    var rememberLogin by remember { mutableStateOf(false) }
    var link by remember { mutableStateOf(invitation.orEmpty()) }
    val code = inviteCode(link)
    val register = invitation != null
    if (register) {
        OutlinedTextField(link, { link = it }, label = { Text("Invitasjonslenke") },
            singleLine = true, visualTransformation = PasswordVisualTransformation())
        Text(if (code == null) "Lim inn hele lenken fra administratoren." else "Velg brukernavn og passord.")
    }
    OutlinedTextField(name, { name = it }, label = { Text("Brukernavn") }, singleLine = true)
    OutlinedTextField(password, { password = it }, label = { Text(if (register) "Passord (minst 12 tegn)" else "Passord") },
        visualTransformation = PasswordVisualTransformation(), singleLine = true)
    if (register) {
        OutlinedTextField(repeated, { repeated = it }, label = { Text("Gjenta passord") },
            visualTransformation = PasswordVisualTransformation(), singleLine = true)
    }
    if (vault.available) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(rememberLogin, { rememberLogin = it })
            Text("Husk med biometri på denne enheten")
        }
    }
    Button(onClick = {
        val user = name.trim()
        val secret = password
        val save = rememberLogin
        store.login(user, secret, code) {
            if (save) vault.save(user, secret) { store.message = it }
        }
    }, enabled = !store.busy && name.isNotBlank() && password.isNotBlank() &&
        (!register || (code != null && password.length >= 12 && repeated == password))) {
        Text(if (register) "Opprett konto og logg inn" else "Logg inn")
    }
    if (!register) {
        ForgetLogin(store)
        TextButton(onClick = { store.invitation = "" }) { Text("Bruk invitasjon") }
    }
}

@Composable
fun ChangePassword(store: Store) {
    var editing by remember { mutableStateOf(false) }
    OutlinedButton(onClick = { editing = true }) { Text("Endre passord") }
    if (!editing) return
    val activity = LocalActivity.current as FragmentActivity
    var current by remember { mutableStateOf("") }
    var next by remember { mutableStateOf("") }
    var repeated by remember { mutableStateOf("") }
    Panel("Endre passord", { if (!store.busy) editing = false }) {
        OutlinedTextField(current, { current = it }, label = { Text("Nåværende passord") },
            singleLine = true, visualTransformation = PasswordVisualTransformation())
        OutlinedTextField(next, { next = it }, label = { Text("Nytt passord") },
            singleLine = true, visualTransformation = PasswordVisualTransformation())
        OutlinedTextField(repeated, { repeated = it }, label = { Text("Gjenta nytt passord") },
            singleLine = true, visualTransformation = PasswordVisualTransformation())
        Text("Bruk 12–72 byte. Andre økter avsluttes. Aktiver biometri på nytt neste gang du logger inn.")
        if (repeated.isNotEmpty() && repeated != next) Text("Passordene er ikke like.")
        Button(enabled = !store.busy && current.isNotEmpty() && current != next &&
            next.toByteArray().size in 12..72 && repeated == next, onClick = {
            store.changePassword(current, next) {
                editing = false
                BiometricLogin(activity).clear()
            }
        }) { Text("Endre passord") }
    }
}

@Composable
fun ForgetLogin(store: Store? = null) {
    val activity = LocalActivity.current as FragmentActivity
    val vault = remember { BiometricLogin(activity) }
    var removed by remember { mutableStateOf(false) }
    if (!removed && vault.saved) {
        if (store != null && vault.available) {
            OutlinedButton(onClick = {
                vault.read({ store.message = it }) { name, password -> store.login(name, password) }
            }, enabled = !store.busy) { Text("Logg inn med biometri") }
        }
        TextButton(onClick = { vault.clear(); removed = true }) { Text("Fjern biometrisk innlogging") }
    }
}

private class BiometricLogin(private val activity: FragmentActivity) {
    private val alias = "assistia-login"
    private val prefs = activity.getSharedPreferences(alias, 0)
    private val keys get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private val strong = BiometricManager.Authenticators.BIOMETRIC_STRONG
    val available get() = BiometricManager.from(activity).canAuthenticate(strong) == BiometricManager.BIOMETRIC_SUCCESS
    val saved get() = prefs.contains("data")

    fun clear() {
        prefs.edit().clear().apply()
        keys.deleteEntry(alias)
    }

    fun save(name: String, password: String, failure: (String) -> Unit) {
        authenticate(true, failure) { cipher ->
            val bytes = JSONArray().put(name).put(password).toString().toByteArray()
            val encrypted = cipher.doFinal(bytes)
            prefs.edit().putString("data", Base64.encodeToString(encrypted, Base64.NO_WRAP))
                .putString("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP)).apply()
        }
    }

    fun read(failure: (String) -> Unit, login: (String, String) -> Unit) {
        authenticate(false, failure) { cipher ->
            val data = Base64.decode(prefs.getString("data", null), Base64.NO_WRAP)
            val credentials = JSONArray(String(cipher.doFinal(data), Charsets.UTF_8))
            login(credentials.getString(0), credentials.getString(1))
        }
    }

    private fun authenticate(encrypt: Boolean, failure: (String) -> Unit, complete: (Cipher) -> Unit) {
        val fallback = "Biometri er ikke tilgjengelig. Bruk brukernavn og passord."
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            if (encrypt) {
                val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setUserAuthenticationRequired(true)
                    .setInvalidatedByBiometricEnrollment(true).build())
                val key = keys.getKey(alias, null) as? SecretKey ?: generator.generateKey()
                cipher.init(Cipher.ENCRYPT_MODE, key)
            } else {
                val iv = Base64.decode(prefs.getString("iv", null), Base64.NO_WRAP)
                cipher.init(Cipher.DECRYPT_MODE, keys.getKey(alias, null), GCMParameterSpec(128, iv))
            }
            val prompt = BiometricPrompt(activity, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    runCatching { complete(result.cryptoObject!!.cipher!!) }.onFailure { failure(fallback) }
                }
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    if (errorCode != BiometricPrompt.ERROR_NEGATIVE_BUTTON && errorCode != BiometricPrompt.ERROR_USER_CANCELED) {
                        failure(errString.toString())
                    }
                }
            })
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(if (encrypt) "Aktiver biometrisk innlogging" else "Logg inn i Assistia")
                .setAllowedAuthenticators(strong).setNegativeButtonText("Avbryt").build()
            prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
        } catch (_: Exception) {
            failure(fallback)
        }
    }
}
