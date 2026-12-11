import SwiftUI

/// Auswahl der Akte für das Diktat (gleicher Dialog wie in der Notizen-App).
/// Oben suchen oder eine neue Akte eingeben, darunter die zuletzt verwendeten Akten (neueste zuerst).
struct CaseFileView: View {
    @Bindable var Prefs: AppSettings
    let Selected: String?
    let OnSelect: (String?) -> Void

    @Environment(\.dismiss) private var Dismiss
    @State private var Input = ""
    @FocusState private var InputFocused: Bool

    private var TrimmedInput: String {
        Input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var Filtered: [String] {
        guard !TrimmedInput.isEmpty else { return Prefs.RecentCaseFiles }
        return Prefs.RecentCaseFiles.filter { $0.localizedCaseInsensitiveContains(TrimmedInput) }
    }

    private var CanAdd: Bool {
        !TrimmedInput.isEmpty &&
            !Prefs.RecentCaseFiles.contains { $0.caseInsensitiveCompare(TrimmedInput) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Akte suchen oder neu eingeben, z. B. 10000/26 BMW", text: $Input)
                        .focused($InputFocused)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(AddInput)
                    if CanAdd {
                        Button {
                            AddInput()
                        } label: {
                            Label("„\(TrimmedInput)“ als Akte hinzufügen", systemImage: "plus.circle.fill")
                        }
                    }
                }

                Section("Zuletzt verwendet") {
                    if Filtered.isEmpty {
                        Text(Prefs.RecentCaseFiles.isEmpty ? "Noch keine Akten angelegt." : "Keine passende Akte.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Filtered, id: \.self) { Name in
                        Button {
                            Choose(Name)
                        } label: {
                            HStack {
                                Text(Name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if Name == Selected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                Prefs.RemoveCaseFile(Name)
                            } label: {
                                Label("Aus Liste entfernen", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                }
            }
            .navigationTitle("Akte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { Dismiss() }
                }
                if Selected != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Keine Akte") {
                            OnSelect(nil)
                            Dismiss()
                        }
                    }
                }
            }
            .onAppear { InputFocused = Prefs.RecentCaseFiles.isEmpty }
        }
    }

    private func AddInput() {
        guard !TrimmedInput.isEmpty else { return }
        // Bereits vorhandene Akte (gleiche Schreibweise ohne Groß/klein) wiederverwenden
        let Existing = Prefs.RecentCaseFiles.first { $0.caseInsensitiveCompare(TrimmedInput) == .orderedSame }
        Choose(Existing ?? TrimmedInput)
    }

    private func Choose(_ Name: String) {
        Prefs.UseCaseFile(Name)
        OnSelect(Name)
        Dismiss()
    }
}
