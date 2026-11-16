import Localization
import SwiftUI

/// One-shot JSON editing for the whole AI configuration (backend, endpoint,
/// model, key, MCP servers, system prompt and the remote-memory worker).
/// The JSON is a patch: keys that are absent keep their current values.
enum AIAdvancedConfigJSON {
    struct Snapshot {
        var backend: String
        var endpoint: String
        var model: String
        var apiKey: String
        var systemPrompt: String
        var mcpServersJSON: String
        var memoryEnabled: Bool
        var memoryEndpoint: String
        var memoryAuthMode: String
        var memorySecret: String
        var memoryScope: String
        var memoryQueryLimit: Int
    }

    struct Patch {
        var backend: String?
        var endpoint: String?
        var model: String?
        var apiKey: String?
        var systemPrompt: String?
        var mcpServersJSON: String?
        var memoryEnabled: Bool?
        var memoryEndpoint: String?
        var memoryAuthMode: String?
        var memorySecret: String?
        var memoryScope: String?
        var memoryQueryLimit: Int?
        var touchedAIKeys = false
        var touchedMemoryKeys = false
    }

    static func encode(_ snapshot: Snapshot) -> String {
        var root: [String: Any] = [
            "backend": snapshot.backend,
            "endpoint": snapshot.endpoint,
            "model": snapshot.model,
            "apiKey": snapshot.apiKey,
            "systemPrompt": snapshot.systemPrompt,
        ]
        if let servers = Self.jsonValue(fromJSONText: snapshot.mcpServersJSON) {
            root["mcpServers"] = servers
        }
        root["memory"] = [
            "enabled": snapshot.memoryEnabled,
            "endpoint": snapshot.memoryEndpoint,
            "authMode": snapshot.memoryAuthMode,
            "secret": snapshot.memorySecret,
            "scope": snapshot.memoryScope,
            "queryLimit": snapshot.memoryQueryLimit,
        ] as [String: Any]
        return pretty(root) ?? "{}"
    }

    /// Returns a per-key error message; never throws.
    static func parse(_ text: String) -> (patch: Patch?, error: String?) {
        guard let data = text.data(using: .utf8) else {
            return (nil, L10n.tr("settings.ai.json.invalid"))
        }
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [.allowFragments])
        } catch {
            return (nil, L10n.tr("settings.ai.json.invalid") + ": " + error.localizedDescription)
        }
        guard let object = root as? [String: Any] else {
            return (nil, L10n.tr("settings.ai.json.invalid") + ": " + L10n.tr("settings.ai.json.object_required"))
        }
        var patch = Patch()
        for (key, value) in object {
            switch key {
            case "backend":
                guard let text = value as? String,
                      ["ollama", "openai-compatible"].contains(text) else {
                    return (nil, "backend: " + L10n.tr("settings.ai.json.bad_backend"))
                }
                patch.backend = text
                patch.touchedAIKeys = true
            case "endpoint", "model", "apiKey", "systemPrompt":
                guard let text = value as? String else {
                    return (nil, "\(key): " + L10n.tr("settings.ai.json.bad_string"))
                }
                switch key {
                case "endpoint": patch.endpoint = text
                case "model": patch.model = text
                case "apiKey": patch.apiKey = text
                default: patch.systemPrompt = text
                }
                patch.touchedAIKeys = true
            case "mcpServers":
                let serialized = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                patch.mcpServersJSON = serialized
                patch.touchedAIKeys = true
            case "proactive":
                // Historical key; accepted so old pastes do not fail, but ignored.
                continue
            case "memory":
                guard let memory = value as? [String: Any] else {
                    return (nil, "memory: " + L10n.tr("settings.ai.json.bad_object"))
                }
                for (memoryKey, memoryValue) in memory {
                    switch memoryKey {
                    case "enabled":
                        guard let flag = memoryValue as? Bool else {
                            return (nil, "memory.enabled: " + L10n.tr("settings.ai.json.bad_bool"))
                        }
                        patch.memoryEnabled = flag
                        patch.touchedMemoryKeys = true
                    case "endpoint", "authMode", "secret", "scope":
                        guard let text = memoryValue as? String else {
                            return (nil, "memory.\(memoryKey): " + L10n.tr("settings.ai.json.bad_string"))
                        }
                        switch memoryKey {
                        case "endpoint": patch.memoryEndpoint = text
                        case "authMode": patch.memoryAuthMode = text
                        case "secret": patch.memorySecret = text
                        default: patch.memoryScope = text
                        }
                        patch.touchedMemoryKeys = true
                    case "queryLimit":
                        guard let number = memoryValue as? Int else {
                            return (nil, "memory.queryLimit: " + L10n.tr("settings.ai.json.bad_int"))
                        }
                        patch.memoryQueryLimit = number
                        patch.touchedMemoryKeys = true
                    default:
                        continue
                    }
                }
            default:
                continue
            }
        }
        return (patch, nil)
    }

    static func prettyPrint(_ text: String) -> String? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.allowFragments]) else {
            return nil
        }
        return pretty(object)
    }

    private static func pretty(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func jsonValue(fromJSONText text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.allowFragments])
    }
}

/// Sheet body for editing the AI config as one JSON document.
struct AIAdvancedConfigEditor: View {
    let initialJSON: String
    /// Applies the draft; returns a localized error string or nil on success.
    let onApply: @MainActor (String) -> String?
    let onCancel: () -> Void
    @State private var draft: String = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.tr("settings.ai.json_edit"))
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(L10n.tr("settings.ai.json.format")) {
                    if let pretty = AIAdvancedConfigJSON.prettyPrint(draft) {
                        draft = pretty
                        errorText = nil
                    } else {
                        errorText = L10n.tr("settings.ai.json.invalid")
                    }
                }
                Button(L10n.tr("settings.ai.json.reload")) {
                    draft = initialJSON
                    errorText = nil
                }
            }
            Text(L10n.tr("settings.ai.json_hint"))
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $draft)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 320)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(errorText == nil ? Color.primary.opacity(0.1) : Color.red.opacity(0.5))
                )
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(L10n.tr("settings.ai.json.cancel"), action: onCancel)
                Button(L10n.tr("settings.ai.json.apply")) {
                    if let failure = onApply(draft) {
                        errorText = failure
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 620, height: 500)
        .onAppear { draft = initialJSON }
    }
}
