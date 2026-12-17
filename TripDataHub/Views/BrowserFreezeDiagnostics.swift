import Foundation

/// Optional observation only; nil in ordinary builds. Never controls an import callback.
enum BrowserPDFDiagnosticStage: String {
    case cookiesReady, downloadStarted, downloadCompleted, blobStarted, blobCompleted
    case importHandoff, importCompleted, callbackIgnored
}
