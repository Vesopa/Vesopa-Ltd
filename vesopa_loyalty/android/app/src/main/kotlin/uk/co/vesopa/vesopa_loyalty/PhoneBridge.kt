package uk.co.vesopa.vesopa_loyalty

import android.app.Activity
import android.os.SystemClock
import android.util.Log
import com.google.firebase.FirebaseException
import com.google.firebase.FirebaseNetworkException
import com.google.firebase.FirebaseTooManyRequestsException
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseAuthException
import com.google.firebase.auth.PhoneAuthCredential
import com.google.firebase.auth.PhoneAuthOptions
import com.google.firebase.auth.PhoneAuthProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

/**
 * Proving a mobile number with Firebase Authentication (2026-10-13).
 *
 * Firebase texts the code, to any country, and answers a Firebase ID token
 * whose phone_number is the proved number; the server checks that token
 * (vesopa_server/src/firebase_phone.js). The texts used to go through
 * Postcoder, which reaches UK mobiles only.
 *
 * Two calls, from lib/platform/firebase_phone.dart:
 *   start(phone)            -> {"verification": id} once the text is sent, or
 *                              {"token": idToken} when Android proved the number
 *                              by itself (instant verification / auto-read)
 *   confirm(verification,code) -> idToken
 * and one the other way, "proved" {token, verification, code}, when Android
 * reads the text after "code sent" was already answered.
 *
 * The member is signed out of Firebase again straight away: Firebase is only
 * the proof here, the venue's own session is what signs them in.
 *
 * A SPENT CODE MUST NEVER FAIL THE MEMBER (2026-12-17). Android reads the text
 * by itself and signs in with it, which spends the code; the member, seeing
 * the code arrive, typed it too, and that second sign-in failed on the spent
 * session with "could not be checked just now (pn)" (pn: the exception's class
 * name, renamed by R8). So a proof Android made is kept per check and handed
 * to a confirm of the same check; a confirm that arrives while Android is
 * still proving waits for it; and a failure answers a short reason code
 * (firebase_phone.dart PhoneReason) taken from Firebase's own stable error
 * code, never a class name. The full exception goes to logcat.
 */
class PhoneBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val auth: FirebaseAuth by lazy { FirebaseAuth.getInstance() }
    private val channel = MethodChannel(messenger, "vesopa_loyalty/phone")

    /** Firebase's resend token, for the number it was given for only. */
    private var resend: PhoneAuthProvider.ForceResendingToken? = null
    private var resendPhone: String? = null

    /** A proof already made for a check, and when. */
    private class Proof(val token: String, val at: Long)

    /** Proofs by verification id: a second confirm of the same check answers this. */
    private val proofs = HashMap<String, Proof>()

    /** Checks Android is proving by itself right now, with the confirms waiting on them. */
    private val proving = HashMap<String, MutableList<() -> Unit>>()

    /** Why a check failed: a PhoneReason code, a short message, Firebase's own code. */
    private class Failure(val reason: String, val message: String, val detail: String? = null)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    // The check page, when it is needed, on the venue's own
                    // address rather than vesopa.firebaseapp.com.
                    call.argument<String>("authDomain")?.takeIf { it.isNotBlank() }?.let { auth.setCustomAuthDomain(it) }
                    start(call.argument<String>("phone").orEmpty(), result)
                }
                "confirm" -> confirm(
                    call.argument<String>("verification").orEmpty(),
                    call.argument<String>("code").orEmpty(),
                    result,
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun start(phone: String, result: MethodChannel.Result) {
        var answered = false
        var sentId: String? = null
        fun once(block: () -> Unit) {
            if (!answered) {
                answered = true
                block()
            }
        }
        val callbacks = object : PhoneAuthProvider.OnVerificationStateChangedCallbacks() {
            override fun onVerificationCompleted(credential: PhoneAuthCredential) {
                // Instant verification (no text at all), or the text read by
                // Android after "code sent" was answered: Dart is told, so the
                // member never has to type it (owner, 2026-10-23), and any
                // confirm of this check waits for this proof rather than
                // racing it with the same, soon spent, code.
                val id = sentId
                if (id != null) proving.getOrPut(id) { mutableListOf() }
                tokenFor(credential) { token, failure ->
                    val sent = sentId
                    if (token != null && sent != null) keep(sent, token)
                    if (!answered) {
                        once {
                            if (token != null) result.success(mapOf("token" to token))
                            else fail(result, failure ?: failed())
                        }
                    } else if (token != null) {
                        channel.invokeMethod(
                            "proved",
                            mapOf("token" to token, "verification" to sent, "code" to credential.smsCode),
                        )
                    }
                    if (id != null) proving.remove(id)?.forEach { it() }
                }
            }

            override fun onVerificationFailed(e: FirebaseException) {
                once { fail(result, reason(e, "verifyPhoneNumber")) }
            }

            override fun onCodeSent(id: String, token: PhoneAuthProvider.ForceResendingToken) {
                sentId = id
                resend = token
                resendPhone = phone
                once { result.success(mapOf("verification" to id)) }
            }
        }
        // Firebase's resend token belongs to the number it came with.
        val again = resend?.takeIf { resendPhone == phone }
        val options = PhoneAuthOptions.newBuilder(auth)
            .setPhoneNumber(phone)
            .setTimeout(60L, TimeUnit.SECONDS)
            .setActivity(activity)
            .setCallbacks(callbacks)
            .apply { again?.let { setForceResendingToken(it) } }
            .build()
        PhoneAuthProvider.verifyPhoneNumber(options)
    }

    private fun confirm(verification: String, code: String, result: MethodChannel.Result) {
        if (verification.isEmpty()) {
            fail(result, Failure("expired", "That code has expired. Send a new one."))
            return
        }
        // Already proved (Android read the text, or an earlier confirm): the
        // number is proved for this check whatever was typed since.
        kept(verification)?.let {
            result.success(it)
            return
        }
        // Android is proving it right now: wait for that, then look again.
        proving[verification]?.let { waiting ->
            waiting.add { confirm(verification, code, result) }
            return
        }
        if (code.isEmpty()) {
            fail(result, Failure("wrong_code", "Wrong code. Check it and try again."))
            return
        }
        tokenFor(PhoneAuthProvider.getCredential(verification, code)) { token, failure ->
            if (token != null) {
                keep(verification, token)
                result.success(token)
                return@tokenFor
            }
            // Spent by Android's own proof meanwhile: that proof stands.
            val proved = kept(verification)
            if (proved != null) result.success(proved)
            else fail(result, failure ?: failed())
        }
    }

    private fun keep(verification: String, token: String) {
        val now = SystemClock.elapsedRealtime()
        proofs.entries.removeAll { now - it.value.at > KEEP_MS }
        proofs[verification] = Proof(token, now)
    }

    private fun kept(verification: String): String? {
        val proof = proofs[verification] ?: return null
        if (SystemClock.elapsedRealtime() - proof.at > KEEP_MS) {
            proofs.remove(verification)
            return null
        }
        return proof.token
    }

    private fun tokenFor(credential: PhoneAuthCredential, done: (String?, Failure?) -> Unit) {
        auth.signInWithCredential(credential)
            .addOnSuccessListener { signedIn ->
                val user = signedIn.user
                if (user == null) {
                    done(null, failed())
                    return@addOnSuccessListener
                }
                user.getIdToken(true)
                    .addOnSuccessListener { t ->
                        auth.signOut()
                        val token = t.token
                        if (token.isNullOrEmpty()) done(null, failed()) else done(token, null)
                    }
                    .addOnFailureListener { e ->
                        auth.signOut()
                        done(null, reason(e, "getIdToken"))
                    }
            }
            .addOnFailureListener { e -> done(null, reason(e, "signInWithCredential")) }
    }

    private fun fail(result: MethodChannel.Result, failure: Failure) =
        result.error(failure.reason, failure.message, failure.detail)

    private fun failed(detail: String? = null) =
        Failure("failed", "That code did not work. Send a new one.", detail)

    /**
     * Firebase's failure as a PhoneReason. Matched on FirebaseAuthException's
     * errorCode, a stable string that R8 does not rename, and on the
     * exception's type for the two that carry none; the messages are Dart's
     * (firebase_phone.dart phoneReasonMessage), here only as a fallback.
     */
    private fun reason(e: Exception, step: String): Failure {
        val code = (e as? FirebaseAuthException)?.errorCode.orEmpty()
        Log.w(TAG, "Firebase phone check failed at $step (${code.ifEmpty { e.javaClass.name }}): ${e.message}", e)
        val detail = code.ifEmpty { null }
        return when {
            e is FirebaseNetworkException -> Failure("network", "No connection. Check your signal.", detail)
            e is FirebaseTooManyRequestsException -> Failure("too_many", "Too many tries. Wait a few minutes.", detail)
            code == "ERROR_INVALID_VERIFICATION_CODE" || code == "ERROR_MISSING_VERIFICATION_CODE" ->
                Failure("wrong_code", "Wrong code. Check it and try again.", detail)
            code == "ERROR_SESSION_EXPIRED" || code == "ERROR_INVALID_VERIFICATION_ID" ||
                code == "ERROR_MISSING_VERIFICATION_ID" ->
                Failure("expired", "That code has expired. Send a new one.", detail)
            code == "ERROR_TOO_MANY_REQUESTS" || code == "ERROR_QUOTA_EXCEEDED" ->
                Failure("too_many", "Too many tries. Wait a few minutes.", detail)
            code == "ERROR_INVALID_PHONE_NUMBER" || code == "ERROR_MISSING_PHONE_NUMBER" ->
                Failure("bad_number", "Check the country and the number.", detail)
            code == "ERROR_NETWORK_REQUEST_FAILED" ->
                Failure("network", "No connection. Check your signal.", detail)
            code == "ERROR_WEB_CONTEXT_CANCELED" || code == "ERROR_WEB_CONTEXT_CANCELLED" ->
                Failure("cancelled", "The check was stopped. Try again.", detail)
            code in NOT_ALLOWED ->
                Failure("not_allowed", "Text codes are not working just now. Sign in another way below.", detail)
            else -> failed(detail)
        }
    }

    private companion object {
        const val TAG = "PhoneBridge"

        /** Firebase ID tokens last an hour; well inside that. */
        const val KEEP_MS = 50L * 60L * 1000L

        /** The app itself cannot text codes: no retry helps, another way in does. */
        val NOT_ALLOWED = setOf(
            "ERROR_APP_NOT_AUTHORIZED",
            "ERROR_MISSING_CLIENT_IDENTIFIER",
            "ERROR_OPERATION_NOT_ALLOWED",
            "ERROR_INVALID_APP_CREDENTIAL",
            "ERROR_MISSING_APP_CREDENTIAL",
            "ERROR_API_NOT_AVAILABLE",
            "ERROR_INVALID_API_KEY",
        )
    }
}
