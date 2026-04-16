//
//  AdyenBankAccountWebViewController.swift
//  SCManager
//
//  Created by Shyam Changela on 19/04/23.
//

import UIKit
import WebKit

/// Delegate to receive outcomes from the Adyen bank-account (Plaid) web flow.
public protocol AdyenBankAccountWebViewDelegate: AnyObject {
    /// Called when the bank-account linking flow finishes successfully.
    /// - Parameter redirectURL: The deep-link URL that Plaid returned after success.
    func adyenBankAccountWebView(_ viewController: AdyenBankAccountWebViewController,
                                 didSucceedWithRedirectURL redirectURL: URL)

    /// Called when the user cancels the flow or the flow finishes with an error.
    func adyenBankAccountWebView(_ viewController: AdyenBankAccountWebViewController,
                                 didFailWithError error: Error?)
}

/// A view controller that hosts the Adyen / Plaid bank-account linking page inside
/// a `WKWebView` and correctly intercepts the post-OAuth redirect.
///
/// **Root cause of the "Safari cannot open the page because the address is invalid"
/// error:** After the user completes bank-account verification on `secure.plaid.com`,
/// Plaid issues a redirect to the `oauth_redirect_uri` you supplied when you created
/// the Link token.  That URI typically uses a custom app URL-scheme
/// (e.g. `myapp://plaid-oauth`) or a universal-link path.  `WKWebView` does not
/// forward custom schemes to `UIApplication` by default, so it tries – and fails –
/// to load the URL itself, producing the invalid-address alert.
///
/// **Fix:** Implement `webView(_:decidePolicyFor:decisionHandler:)` from
/// `WKNavigationDelegate`.  For every URL that is not `http` or `https`, cancel the
/// WebView navigation and either open it via `UIApplication.shared.open(_:)` (which
/// hands it back to the OS / your app's URL handler) or fire the delegate callback
/// directly so the caller can act on it.
public class AdyenBankAccountWebViewController: UIViewController {

    // MARK: - Public

    /// The URL to load in the web view (the Adyen/Plaid hosted link URL).
    public var startURL: URL?

    /// Receives success / failure callbacks.
    public weak var delegate: AdyenBankAccountWebViewDelegate?

    /// URL schemes that the web view is allowed to navigate to natively.
    /// All other schemes are intercepted and routed back to the app.
    /// Defaults to `["https", "http", "about", "blob"]`.
    public var allowedSchemes: Set<String> = ["https", "http", "about", "blob"]

    // MARK: - Private

    private lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.translatesAutoresizingMaskIntoConstraints = false
        return wv
    }()

    private lazy var activityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(activityIndicatorStyle: .gray)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.hidesWhenStopped = true
        return indicator
    }()

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        setupWebView()
        setupActivityIndicator()
        loadStartURL()
    }

    // MARK: - Setup

    private func setupWebView() {
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setupActivityIndicator() {
        view.addSubview(activityIndicator)
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func loadStartURL() {
        guard let url = startURL else { return }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        webView.load(request)
    }

    // MARK: - Helpers

    /// Returns `true` when `url` uses a scheme that the web view may load natively.
    private func isAllowedScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return allowedSchemes.contains(scheme)
    }

    /// Opens `url` via `UIApplication` (hands it to the OS / registered URL handlers).
    /// Falls back to notifying the delegate so the caller can act on it.
    private func routeCustomSchemeURL(_ url: URL) {
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                guard let self = self else { return }
                if opened {
                    self.delegate?.adyenBankAccountWebView(self, didSucceedWithRedirectURL: url)
                } else {
                    let error = NSError(
                        domain: "AdyenBankAccountWebViewController",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not open redirect URL: \(url.absoluteString)"]
                    )
                    self.delegate?.adyenBankAccountWebView(self, didFailWithError: error)
                }
            }
        } else {
            // The scheme is not registered with UIApplication (e.g. the host app
            // uses universal links).  Deliver it straight to the delegate so the
            // caller can handle the OAuth result themselves.
            delegate?.adyenBankAccountWebView(self, didSucceedWithRedirectURL: url)
        }
    }
}

// MARK: - WKNavigationDelegate

extension AdyenBankAccountWebViewController: WKNavigationDelegate {

    /// **Core fix for the "address is invalid" error.**
    ///
    /// `WKWebView` calls this before loading any URL.  We inspect the scheme:
    /// - Allowed schemes (`https`, `http`, …) → let the web view handle them.
    /// - Everything else (custom app schemes, `plaid-redirect://`, etc.) →
    ///   cancel the web-view navigation and route the URL back to the OS/delegate.
    public func webView(_ webView: WKWebView,
                        decidePolicyFor navigationAction: WKNavigationAction,
                        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        if isAllowedScheme(url) {
            decisionHandler(.allow)
        } else {
            // Cancel the WebView navigation to prevent the "address is invalid" error,
            // then route the URL appropriately.
            decisionHandler(.cancel)
            routeCustomSchemeURL(url)
        }
    }

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activityIndicator.startAnimating()
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        activityIndicator.stopAnimating()
    }

    public func webView(_ webView: WKWebView,
                        didFailProvisionalNavigation navigation: WKNavigation!,
                        withError error: Error) {
        activityIndicator.stopAnimating()
        // Ignore errors caused by the cancelled custom-scheme navigations
        // (NSURLErrorCancelled / -999) — those are expected and handled above.
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        delegate?.adyenBankAccountWebView(self, didFailWithError: error)
    }

    public func webView(_ webView: WKWebView,
                        didFail navigation: WKNavigation!,
                        withError error: Error) {
        activityIndicator.stopAnimating()
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        delegate?.adyenBankAccountWebView(self, didFailWithError: error)
    }
}
