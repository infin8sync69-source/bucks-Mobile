"""Fails when ios/App/PrivacyInfo.xcprivacy and the App Privacy table in store/APP_STORE_CONNECT.md (the answers given in App Store
Connect) list different data types. App Review compares the manifest with those answers, and the two drifted apart once already."""
import pathlib, plistlib, re, sys
root = pathlib.Path(__file__).resolve().parent.parent
NAMES = {  # Apple's manifest keys -> the names App Store Connect (and the doc) use
    "Name": "Name", "EmailAddress": "Email Address", "PhoneNumber": "Phone Number", "PhysicalAddress": "Physical Address",
    "OtherUserContactInfo": "Other User Contact Info", "Health": "Health", "Fitness": "Fitness", "PaymentInfo": "Payment Info",
    "CreditInfo": "Credit Info", "OtherFinancialInfo": "Other Financial Info", "PreciseLocation": "Precise Location",
    "CoarseLocation": "Coarse Location", "SensitiveInfo": "Sensitive Info", "Contacts": "Contacts", "EmailsOrTextMessages": "Emails or Text Messages",
    "PhotosorVideos": "Photos or Videos", "AudioData": "Audio Data", "GameplayContent": "Gameplay Content", "CustomerSupport": "Customer Support",
    "OtherUserContent": "Other User Content", "BrowsingHistory": "Browsing History", "SearchHistory": "Search History", "UserID": "User ID",
    "DeviceID": "Device ID", "PurchaseHistory": "Purchase History", "ProductInteraction": "Product Interaction", "AdvertisingData": "Advertising Data",
    "OtherUsageData": "Other Usage Data", "CrashData": "Crash Data", "PerformanceData": "Performance Data",
    "OtherDiagnosticData": "Other Diagnostic Data", "OtherDataTypes": "Other Data Types",
}
manifest = plistlib.loads((root / "ios/App/PrivacyInfo.xcprivacy").read_bytes())
declared = {NAMES.get(d["NSPrivacyCollectedDataType"].removeprefix("NSPrivacyCollectedDataType"), d["NSPrivacyCollectedDataType"])
            for d in manifest.get("NSPrivacyCollectedDataTypes", [])}
doc = (root / "store/APP_STORE_CONNECT.md").read_text()
apple = doc.split("## App Privacy", 1)[1].split("\n## ", 1)[0]
documented = set()
for row in re.findall(r"^\|([^|\n]+)\|([^|\n]+)\|", apple, re.M):
    if row[0].strip() in ("Category", "Apple category") or set(row[0].strip()) <= {"-"}: continue
    documented |= {t.strip() for t in row[1].split(",") if t.strip()}
problems = [f"in the manifest, not in store/APP_STORE_CONNECT.md: {t}" for t in sorted(declared - documented)] + \
           [f"in store/APP_STORE_CONNECT.md, not in the manifest: {t}" for t in sorted(documented - declared)]
for p in problems: print(p)
if problems: sys.exit(1)
print(f"ok: the manifest and APP_STORE_CONNECT.md list the same {len(declared)} data types")
