import SwiftUI
import UniformTypeIdentifiers

public struct WorkspaceSettingRow: View {
    public let field: WorkspaceField
    public let enabled: Bool
    public let changed: (Any) -> Void
    @State private var text = ""

    public init(field: WorkspaceField, enabled: Bool, changed: @escaping (Any) -> Void) {
        self.field = field
        self.enabled = enabled
        self.changed = changed
    }

    public var body: some View {
        Group {
            if field.readOnly == true {
                LabeledContent(field.label, value: field.value.display)
            } else if let options = field.options {
                Picker(field.label, selection: Binding(get: { field.value.display }, set: { changed($0) })) {
                    ForEach(options) { option in
                        Text(option.label).tag(option.id)
                    }
                }
            } else if case .bool(let value) = field.value {
                Toggle(field.label, isOn: Binding(get: { value }, set: { changed($0) }))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(field.label, text: $text)
                        .keyboardType(field.value.isNumber ? .decimalPad : .default)
                        .onAppear { text = field.value.display }
                    Button("Apply \(field.label)") {
                        if case .number = field.value {
                            if let value = Double(text) { changed(value) }
                        } else {
                            changed(text)
                        }
                    }
                    .buttonStyle(.bordered)
                    .minTouchTarget()
                }
            }
        }
        .disabled(!enabled)
    }
}

public struct WorkspaceFile: FileDocument {
    public static var readableContentTypes: [UTType] { [.data] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
