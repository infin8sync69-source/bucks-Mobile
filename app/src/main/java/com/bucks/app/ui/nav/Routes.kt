package com.bucks.app.ui.nav

import android.net.Uri

object Routes {
    const val SPLASH = "splash"; const val INTRO = "intro"; const val LOGIN = "login"; const val OTP = "otp"; const val SIGNUP_EMAIL = "signupEmail"; const val PROFILE = "profile"
    const val HOME = "home"; const val FEED = "feed"; const val SERVICES = "services"; const val SPACES = "spaces"; const val SPACES_AT = "spaces?deal={deal}&type={type}"; fun spaces(deal: String, type: String? = null) = "spaces?deal=$deal" + (type?.let { "&type=$it" } ?: ""); const val SYNC_SUGGEST = "sync-suggest"; const val PAGE_SYNC = "page_sync/{id}"; const val BOOK = "book?use={use}"; fun book(use: String) = "book?use=$use"; const val BOOKING = "booking/{id}"; fun booking(id: String) = "booking/${Uri.encode(id)}"; const val MY_BOOKINGS = "bookings"; const val VEHICLE_JOBS = "vehicle-jobs"; const val FLEET = "fleet"; const val VEHICLE_OFFERS = "vehicle-offers/{id}"; fun vehicleOffers(id: String) = "vehicle-offers/${Uri.encode(id)}"; fun pageSync(id: String) = "page_sync/${Uri.encode(id)}"; const val RECOMMENDED = "recommended"; const val ACCOUNT = "account"; const val ACTIVITY = "account?tab=activity"; const val YOU_HUB = "you-hub"
    const val SEARCH = "search"; const val PROVIDER = "provider/{id}"; const val CART = "cart"; const val ORDER = "order/{id}"; const val REQUEST = "request/{id}"; const val REQUEST_STATUS = "requestStatus/{id}"
    const val DESTINATION = "destination"; const val CHOOSE_RIDE = "chooseRide"; const val CONFIRM_PICKUP = "confirmPickup"; const val SEARCHING = "searching"; const val DRIVER_FOUND = "driverFound"; const val IN_RIDE = "inRide"; const val PAY = "pay"; const val RATE_RIDE = "rateRide"
    const val PRO_CREATE = "proCreate"; const val LISTINGS = "listings"; const val VEHICLE_FORM = "vehicle"; const val ADD_SKILL = "skill"; const val EARNINGS = "earnings"
    const val SYNC = "sync"; const val MOMENTS = "moments/{author}"; const val MOMENT_NEW = "moment/new"
    /** Social wave 1: a public post as a Moment sticker, and the posts I saved. */
    const val MOMENT_FROM_POST = "moment/from-post/{id}"; fun momentFromPost(id: String) = "moment/from-post/${Uri.encode(id)}"; const val SAVED = "saved"
    /** Social wave 1, Brief 3: a plan link or reminder; the screen finds the plan's chat and opens it (ui/social/Plans.kt). */
    const val PLAN = "plan/{id}"; fun plan(id: String) = "plan/${Uri.encode(id)}"
    const val SETTINGS_PRIVACY = "settings/privacy"; const val AI_CONSENT = "settings/cloud-ai"; const val ASSISTANT = "assistant"; const val SETTINGS_NOTIFS = "settings/notifications"; const val SETTINGS_APPEARANCE = "settings/appearance"; const val SETTINGS_BLOCKED = "settings/blocked"; const val SETTINGS_MAP = "settings/map"; const val SETTINGS_CLOSE = "settings/close"
    fun moments(author: String) = "moments/${Uri.encode(author)}"
    // ---- cloud marketplace (reserved names; each feature owns its screens, see docs/FEATURE_CONTRACT.md) ----
    const val LISTING = "l/{id}?as={as}"; fun listing(id: String, asCustomer: Boolean = false) = "l/${Uri.encode(id)}" + (if (asCustomer) "?as=customer" else "")                       // universal profile: business / skill / driver
    const val MY_LISTINGS = "my/listings"; const val MY_VEHICLES = "my/vehicles"; const val VEHICLE_STATS = "my/vehicle-stats"
    /** The Studio's dashboard for one of my listings; BUCKS_ID is my ID card. */
    const val STUDIO_LISTING = "studio/{id}"; fun studioListing(id: String) = "studio/${Uri.encode(id)}"; const val BUCKS_ID = "bucks-id"; const val CONTACTS = "contacts"; const val MAPS = "maps"; const val POST = "post/{id}"; fun post(id: String) = "post/${Uri.encode(id)}"
    const val LISTING_EDIT = "edit-listing?id={id}&kind={kind}&service={service}&type={type}"
    /**
     * [service]: the Services tile a new shop starts under (FOOD, GROCERY, ...), from "List it" on a locked tile.
     * [type]: the page type a new business starts as (ui/PageTypes.kt: LOCAL_SERVICE, NGO_CHARITY, ...), from the type picker.
     */
    fun listingEdit(id: String?, kind: String, service: String? = null, type: String? = null) = "edit-listing?kind=$kind" + (id?.let { "&id=${Uri.encode(it)}" } ?: "") + (service?.let { "&service=$it" } ?: "") + (type?.let { "&type=$it" } ?: "")
    /** The documents a listing's service needs (services.sql). */
    const val LISTING_DOCS = "listing-docs/{id}"; fun listingDocs(id: String) = "listing-docs/${Uri.encode(id)}"
    /** The documents a profile shows to visitors (showcase_docs.sql); not the compliance documents above. */
    const val SHOWCASE_DOCS = "showcase-docs/{id}"; fun showcaseDocs(id: String) = "showcase-docs/${Uri.encode(id)}"
    /** Bucks staff: documents waiting for review. */
    const val STAFF_REVIEW = "staff/review"
    const val ITEM_EDIT = "edit-item/{listing}?item={item}"; fun itemEdit(listing: String, item: String?) = "edit-item/${Uri.encode(listing)}" + (item?.let { "?item=${Uri.encode(it)}" } ?: "")
    const val VEHICLE_EDIT = "edit-vehicle?id={id}&kind={kind}"
    fun vehicleEdit(id: String?, kind: String? = null): String {
        val qs = listOfNotNull(id?.let { "id=${Uri.encode(it)}" }, kind?.let { "kind=${Uri.encode(it)}" })
        return if (qs.isEmpty()) "edit-vehicle" else "edit-vehicle?" + qs.joinToString("&")
    }
    const val RECOMMEND_SHOW = "recommend/{id}"; fun recommendShow(id: String) = "recommend/${Uri.encode(id)}"; const val RECOMMEND_SCAN = "recommend-scan"
    const val REFERRALS = "referrals"
    const val MEMBERS = "members/{id}"; fun members(id: String) = "members/${Uri.encode(id)}"; const val INVITES = "invites"
    const val CLOUD_CART = "cloud-cart"; const val CLOUD_ORDER = "cloud-order/{id}"; fun cloudOrder(id: String) = "cloud-order/${Uri.encode(id)}"
    const val MY_ORDERS = "my/orders"; const val VENDOR_ORDERS = "orders-for/{id}"; fun vendorOrders(id: String) = "orders-for/${Uri.encode(id)}"
    const val DELIVERY_TRACK = "delivery/{id}"; fun deliveryTrack(id: String) = "delivery/${Uri.encode(id)}"
    const val PAYMENT_QR = "my/payment-qr"
    const val LISTING_JOBS = "jobs-of/{id}"; fun listingJobs(id: String) = "jobs-of/${Uri.encode(id)}"; const val JOB = "job/{id}"; fun job(id: String) = "job/${Uri.encode(id)}"
    const val JOB_NEW = "new-job/{id}"; fun jobNew(id: String) = "new-job/${Uri.encode(id)}"; const val MY_APPLICATIONS = "my/applications"; const val JOB_EDIT = "edit-job/{id}"; fun jobEdit(id: String) = "edit-job/${Uri.encode(id)}"; const val JOBS_NEAR = "jobs-near"
    const val GROUP_NEW = "new-group"
    const val MESSAGES = "messages"; const val CREATE_POST = "post/new"; const val CHAT = "chat/{id}"
    fun provider(id: String, tab: String? = null) = "provider/${Uri.encode(id)}" + (if (tab != null) "?tab=$tab" else "")
    fun order(id: String) = "order/${Uri.encode(id)}"
    fun request(id: String) = "request/${Uri.encode(id)}"
    fun requestStatus(id: String) = "requestStatus/${Uri.encode(id)}"
    fun chat(id: String) = "chat/${Uri.encode(id)}"
    // ---- social screens (ui/social/*), hosted by the one app shell in ui/BucksAppUi.kt ----
    const val DISCOVER = "discover"; const val CHATS = "chats"; const val ME = "me"; const val NOTIFICATIONS = "notifications"
    const val PERSON = "person/{id}"; fun person(id: String) = "person/${Uri.encode(id)}"
    /** Installed build and every published test build; switch to a newer one (ui/screens/AppVersionsScreen.kt). */
    const val APP_VERSIONS = "settings/app-versions"
    /** My Pro profile (editable), and someone else's (ui/screens/pro/ProProfileScreen.kt). */
    const val PRO_PROFILE = "pro"; const val PRO_ONBOARD = "pro-start"; const val PRO_PERSON = "pro/{id}"; fun proPerson(id: String) = "pro/${Uri.encode(id)}"
    const val LANGUAGE = "onboarding/language"; const val NAME = "onboarding/name"; const val GUARDIAN = "onboarding/guardian"
    /** The last onboarding step: a picture, gender and a line about me, every one optional (ui/onboarding/OnboardingScreens.kt). */
    const val ABOUT = "onboarding/about"
    const val SETTINGS = "settings"; const val HELP = "help"; const val SAFETY_CENTER = "settings/safety"; const val STAFF_REPORTS = "staff/reports"; const val FEEDBACK = "feedback"
}
