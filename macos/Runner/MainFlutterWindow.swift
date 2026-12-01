import Cocoa
import Combine
import FlutterMacOS
import NaturalLanguage
import SwiftUI
import Translation

class MainFlutterWindow: NSWindow {
  private let translate = TranslateChannel()

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(
      name: "irc_client/translate",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      self?.translate.handle(call, host: { [weak self] in self }, result: result)
    }

    super.awakeFromNib()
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

  func handle(_ call: FlutterMethodCall, host: () -> NSWindow?, result: @escaping FlutterResult) {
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
  private func attach(_ host: NSWindow?) -> MessageTranslator? {
    if let translator = translator as? MessageTranslator { return translator }
    guard let host else { return nil }
    let created = MessageTranslator()
    let view = MessageTranslatorView(translator: created)
    guard let content = host.contentView else { return nil }
    let hosted = NSHostingView(rootView: view)
    hosted.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
    hosted.setAccessibilityHidden(true)
    content.addSubview(hosted)
    translator = created
    return created
  }
}
