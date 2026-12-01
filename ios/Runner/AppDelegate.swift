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
  /// Counts the jobs started, so a watchdog only stops its own.
  private var started = 0
  private var entered = 0

  func translate(_ job: Job) {
    queue.append(job)
    next()
  }

  private func next() {
    guard !running, let job = queue.first else { return }
    running = true
    started += 1
    let turn = started
    let wanted = TranslationSession.Configuration(source: job.source, target: job.target)
    if configuration?.source == wanted.source, configuration?.target == wanted.target {
      configuration?.invalidate()
    } else {
      configuration = wanted
    }
    // The view never got its session: give up rather than hold up the rest.
    // (Once it has, it may wait as long as a language download takes.)
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 15_000_000_000)
      guard let self, self.running, self.started == turn, self.entered < turn,
        !self.queue.isEmpty
      else { return }
      let job = self.queue.removeFirst()
      job.done(.failure(CocoaError(.featureUnsupported)))
      self.running = false
      self.configuration = nil
      self.next()
    }
  }

  func run(_ session: TranslationSession) async {
    guard running, entered < started, !queue.isEmpty else { return }
    entered = started
    let job = queue.removeFirst()
    do {
      let r: TranslationSession.Response
      do {
        r = try await session.translate(job.text)
      } catch where !Self.cancelled(error) {
        // The translator's first use can fail; once more.
        r = try await session.translate(job.text)
      }
      job.done(.success((r.targetText, r.sourceLanguage.minimalIdentifier)))
    } catch {
      job.done(.failure(error))
    }
    running = false
    next()
  }

  static func cancelled(_ error: Error) -> Bool {
    error is CancellationError || (error as? CocoaError)?.code == .userCancelled
  }

  /// The code the app shows a message for.
  static func code(_ error: Error) -> String {
    if cancelled(error) { return "cancelled" }
    switch error {
    case TranslationError.unsupportedLanguagePairing, TranslationError.unsupportedSourceLanguage,
      TranslationError.unsupportedTargetLanguage:
      return "unsupported"
    case TranslationError.unableToIdentifyLanguage: return "unknown-language"
    default: return "failed"
    }
  }

  /// The language of [text], or nil when it's too short to tell (the system
  /// then asks).
  static func detect(_ text: String, sure: Double = 0.5) -> Locale.Language? {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > sure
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
/// macOS 15), `languages` (what it knows) and `translate` {text, to, from?}
/// -> {text, from}. `from` is what the person writes in: used unless the
/// text is clearly something else.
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
    case "languages":
      Task {
        let all = await LanguageAvailability().supportedLanguages
        result(all.map { $0.minimalIdentifier })
      }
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
        var source = MessageTranslator.detect(text)
        if let from = args["from"] {
          source = MessageTranslator.detect(text, sure: 0.9) ?? Locale.Language(identifier: from)
        }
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
              result(
                FlutterError(code: MessageTranslator.code(error), message: "\(error)", details: nil))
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
