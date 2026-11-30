import Combine
import Flutter
import NaturalLanguage
import SwiftUI
import Translation
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Asks iOS for a little more time after the app leaves the screen (about
  /// 30 seconds), so the IRC connection can still deliver a private message
  /// or mention as a notification. iOS suspends the app when it runs out;
  /// the app reconnects when it comes back (docs/features/background.md).
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // flutter_local_notifications handles taps on notifications.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground),
      name: UIApplication.willEnterForegroundNotification, object: nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private let translate = TranslateChannel()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterMethodChannel(
      name: "irc_client/translate",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { [translate] call, result in
      translate.handle(
        call,
        host: {
          UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }
            .first?.rootViewController
        }, result: result)
    }
  }

  @objc private func didEnterBackground() {
    endBackgroundTask()
    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "IRC connection") {
      [weak self] in
      self?.endBackgroundTask()
    }
  }

  @objc private func willEnterForeground() {
    endBackgroundTask()
  }

  private func endBackgroundTask() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }
}

/// Translates one message at a time on the device with Apple's Translation
/// framework (docs/features/translate.md). SwiftUI hands out the session,
/// so an invisible view hosts it; iOS asks before downloading a language.
@available(iOS 18.0, macOS 15.0, *)
@MainActor
final class MessageTranslator: ObservableObject {
  struct Job {
    let text: String
    let source: Locale.Language?
    let target: Locale.Language
    let done: (Result<(text: String, source: String), Error>) -> Void
  }

  @Published var configuration: TranslationSession.Configuration?
  private var queue: [Job] = []
  private var running = false

  func translate(_ job: Job) {
    queue.append(job)
    next()
  }

  private func next() {
    guard !running, let job = queue.first else { return }
    running = true
    let wanted = TranslationSession.Configuration(source: job.source, target: job.target)
    if configuration?.source == wanted.source, configuration?.target == wanted.target {
      configuration?.invalidate()
    } else {
      configuration = wanted
    }
  }

  func run(_ session: TranslationSession) async {
    guard running, !queue.isEmpty else { return }
    let job = queue.removeFirst()
    do {
      let r = try await session.translate(job.text)
      job.done(.success((r.targetText, r.sourceLanguage.minimalIdentifier)))
    } catch {
      job.done(.failure(error))
    }
    running = false
    next()
  }

  /// The language of [text], or nil when it's too short to tell (the system
  /// then asks).
  static func detect(_ text: String) -> Locale.Language? {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.5
    else { return nil }
    return Locale.Language(identifier: best.key.rawValue)
  }
}

@available(iOS 18.0, macOS 15.0, *)
struct MessageTranslatorView: View {
  @ObservedObject var translator: MessageTranslator

  var body: some View {
    Color.clear.translationTask(translator.configuration) { session in
      await translator.run(session)
    }
  }
}

/// `irc_client/translate`: `engine` ("apple", or nil before iOS 18 and
/// macOS 15) and `translate` {text, to} -> {text, from}.
final class TranslateChannel {
  private var translator: AnyObject?

  func handle(_ call: FlutterMethodCall, host: () -> UIViewController?, result: @escaping FlutterResult) {
    guard #available(iOS 18.0, macOS 15.0, *) else {
      result(call.method == "engine" ? nil : FlutterMethodNotImplemented)
      return
    }
    switch call.method {
    case "engine":
      result("apple")
    case "translate":
      guard let args = call.arguments as? [String: String], let text = args["text"],
        let to = args["to"]
      else {
        result(FlutterError(code: "bad-args", message: nil, details: nil))
        return
      }
      MainActor.assumeIsolated {
        guard let translator = attach(host()) else {
          result(FlutterError(code: "unavailable", message: nil, details: nil))
          return
        }
        let target = Locale.Language(identifier: to)
        let source = MessageTranslator.detect(text)
        if let source, source.languageCode == target.languageCode {
          result(FlutterError(code: "same-language", message: nil, details: nil))
          return
        }
        translator.translate(
          .init(text: text, source: source, target: target) { outcome in
            switch outcome {
            case .success(let r):
              result(["text": r.text, "from": r.source])
            case .failure(let error):
              result(FlutterError(code: "failed", message: "\(error)", details: nil))
            }
          })
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @available(iOS 18.0, macOS 15.0, *)
  @MainActor
  private func attach(_ host: UIViewController?) -> MessageTranslator? {
    if let translator = translator as? MessageTranslator { return translator }
    guard let host else { return nil }
    let created = MessageTranslator()
    let view = MessageTranslatorView(translator: created)
    let child = UIHostingController(rootView: view)
    child.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    child.view.backgroundColor = .clear
    child.view.isUserInteractionEnabled = false
    child.view.accessibilityElementsHidden = true
    host.addChild(child)
    host.view.addSubview(child.view)
    child.didMove(toParent: host)
    translator = created
    return created
  }
}
