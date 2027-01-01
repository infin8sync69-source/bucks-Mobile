package com.bucks.app

import android.content.Intent
import android.os.Bundle
import androidx.appcompat.app.AppCompatActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import com.bucks.app.data.Push
import com.bucks.app.ui.BucksAppUi
import com.bucks.app.ui.BucksViewModel
import com.bucks.app.ui.pro.RazorpayBridge
import com.razorpay.Checkout
import com.razorpay.PaymentData
import com.razorpay.PaymentResultWithDataListener

// AppCompatActivity (a FragmentActivity, so BiometricPrompt still works) applies the per-app language on every Android version.
class MainActivity : AppCompatActivity(), PaymentResultWithDataListener {
    override fun onResume() { super.onResume(); com.bucks.app.data.Push.appVisible = true }
    override fun onPause() { com.bucks.app.data.Push.appVisible = false; super.onPause() }

    private val vm: BucksViewModel by viewModels { BucksViewModel.Factory((application as BucksApp).repository) }
    /** Screen a tapped notification asked for ("chat/<id>", "cloud-order/<id>", ...). BucksAppUi opens it once the person is signed in, then clears it. */
    private var startRoute by mutableStateOf<String?>(null)
    private var startAutoAnswer by mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()   // purple launch field (Theme.Bucks.Starting), then Theme.Bucks
        super.onCreate(savedInstanceState)
        runCatching { Checkout.preload(applicationContext) }
        enableEdgeToEdge()
        // Only a fresh launch takes the route from the intent; after a rotation the screen is already where it should be.
        if (savedInstanceState == null) {
            startRoute = Push.routeFrom(intent) ?: com.bucks.app.data.CardText.routeFor(intent?.data?.toString()) ?: com.bucks.app.ui.PendingReferral.capture(intent?.data?.toString())?.let { "referrals" }
            startAutoAnswer = Push.autoAnswerFrom(intent)
            if (startRoute == null) {
                com.bucks.app.data.InstallReferrerReader.checkOnce(applicationContext) {
                    runOnUiThread { if (startRoute == null) startRoute = "referrals" }
                }
            }
        }
        // One app shell, the super-app layout: Home (map, search) · Feed · Services · For you · Profile, with the Bucks Pro menu.
        setContent {
            BucksAppUi(
                vm,
                startRoute = startRoute,
                startAutoAnswer = startAutoAnswer,
                onStartRouteHandled = { startRoute = null; startAutoAnswer = false }
            )
        }
    }

    /** A notification tapped while the app is already open (the tap intent carries FLAG_ACTIVITY_SINGLE_TOP). */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        Push.routeFrom(intent)?.let {
            startRoute = it
            startAutoAnswer = Push.autoAnswerFrom(intent)
        } ?: com.bucks.app.data.CardText.routeFor(intent.data?.toString())?.let {
            // A shared Bucks link (bucks.app/post/<id>, /listing/<id>, /job/<id>): open that screen.
            startRoute = it
        } ?: com.bucks.app.ui.PendingReferral.capture(intent.data?.toString())?.let {
            startRoute = "referrals"
        }
    }

    override fun onPaymentSuccess(razorpayPaymentID: String?, paymentData: PaymentData?) {
        RazorpayBridge.dispatchSuccess(razorpayPaymentID, paymentData)
    }

    override fun onPaymentError(code: Int, response: String?, paymentData: PaymentData?) {
        RazorpayBridge.dispatchError(code, response)
    }
}
