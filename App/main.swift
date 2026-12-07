import ClipKit

// When a key wrapper launches this executable as the helper for a Claude request,
// do that work and exit without starting the UI.
HelperMode.runIfRequested()

TalkSiftApp.main()
