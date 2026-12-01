import SwiftUI
import UIKit
import WebKit

final class StudentWebBridge: ObservableObject {
    weak var webView: WKWebView?

    func checkExamActive(completion: @escaping (Bool) -> Void) {
        guard let webView else {
            completion(false)
            return
        }
        webView.evaluateJavaScript("Boolean(window.__isExamActive && window.__isExamActive())") { result, _ in
            if let b = result as? Bool {
                completion(b)
            } else if let n = result as? NSNumber {
                completion(n.boolValue)
            } else {
                completion(false)
            }
        }
    }

    func notifyNativeViolation(_ reason: String) {
        guard let webView else { return }
        let safe = reason
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let js = "if(window.__nativeViolation){window.__nativeViolation('\(safe)');}"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func stopLoading() {
        webView?.stopLoading()
    }
}

struct StudentWebView: UIViewRepresentable {
    let urlString: String
    let bridge: StudentWebBridge
    var onDialogStateChanged: (Bool) -> Void
    var onLoadError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDialogStateChanged: onDialogStateChanged, onLoadError: onLoadError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.scrollView.keyboardDismissMode = .interactive
        webView.customUserAgent = (webView.value(forKey: "userAgent") as? String ?? "") + " ClassTestiOS/1.0"
        bridge.webView = webView

        if let url = URL(string: urlString) {
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            webView.load(req)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        bridge.webView = uiView
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let onDialogStateChanged: (Bool) -> Void
        let onLoadError: (String) -> Void

        init(onDialogStateChanged: @escaping (Bool) -> Void, onLoadError: @escaping (String) -> Void) {
            self.onDialogStateChanged = onDialogStateChanged
            self.onLoadError = onLoadError
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.code == NSURLErrorCancelled || nsErr.code == 102 { return }
            onLoadError("Не удалось подключиться к серверу учителя. Проверьте точку доступа и код.")
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            onDialogStateChanged(true)
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "ОК", style: .default) { _ in
                self.onDialogStateChanged(false)
                completionHandler()
            })
            topViewController()?.present(alert, animated: true)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            onDialogStateChanged(true)
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in
                self.onDialogStateChanged(false)
                completionHandler(false)
            })
            alert.addAction(UIAlertAction(title: "Да", style: .default) { _ in
                self.onDialogStateChanged(false)
                completionHandler(true)
            })
            topViewController()?.present(alert, animated: true)
        }

        private func topViewController() -> UIViewController? {
            var root = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow }?
                .rootViewController
            while let presented = root?.presentedViewController { root = presented }
            return root
        }
    }
}
