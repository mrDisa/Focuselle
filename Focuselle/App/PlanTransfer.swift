import AppKit
import UniformTypeIdentifiers

extension AppState {
    func transferPlan(importing: Bool) {
        guard canTransferPlan else{return}
        let workspace=proWorkspaceGeneration
        let panel = importing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.message = text("planScope")
        if !importing { panel.nameFieldStringValue = "Focuselle-plan.json" }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard canContinuePlanTransfer(workspace:workspace) else {
            activityLaunchNotice = .init(key:"daySlotChanged");return
        }
        do {
            if importing {
                let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true else { throw CocoaError(.fileReadCorruptFile) }
                guard let size = info.fileSize, size <= SharedPlan.maxBytes else {
                    throw CocoaError(.fileReadTooLarge)
                }
                let transfer = try SharedPlan.read(Data(contentsOf: url))
                try confirmImport(transfer,workspace:workspace)
            } else {
                let data = try SharedPlan.export(from: day, today: LocalDay.string(.now))
                try data.write(to: url, options: .atomic)
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = text("planFileError")
            if (error as? CocoaError)?.code == .fileReadTooLarge {
                alert.informativeText = text("planFileLimit")
            } else if error is DecodingError || (error as? CocoaError)?.code == .fileReadCorruptFile {
                alert.informativeText = text("planInvalid")
            } else {
                alert.informativeText = error.localizedDescription
            }
            alert.runModal()
        }
    }

    private func confirmImport(_ transfer: SharedPlan,workspace:UUID) throws {
        guard canContinuePlanTransfer(workspace:workspace) else{return}
        var preview = try transfer.preview(for: day, catalog: catalog, today: LocalDay.string(.now))
        while canContinuePlanTransfer(workspace:workspace) {
            let alert = planImportAlert(preview)
            guard alert.runModal() == .alertFirstButtonReturn, !preview.additions.isEmpty else { return }
            guard canContinuePlanTransfer(workspace:workspace) else {
                activityLaunchNotice = .init(key:"daySlotChanged");return
            }
            // The modal event loop allows a timer to finish or the local day to change.
            // Reconfirm a changed selection and always keep the latest history and active session.
            let latest = try transfer.preview(for: day, catalog: catalog, today: LocalDay.string(.now))
            if latest != preview {
                preview = latest
                continue
            }
            guard commitCalendarEdit(latest.applying(to:day),workspace:workspace) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return
        }
    }

    func planImportAlert(_ preview: SharedPlan.Preview) -> NSAlert {
        let alert = NSAlert()
        let count = preview.additions.count
        alert.messageText = count > 0 ? "\(text("planToAdd")) · \(count)" : text("planNothingNew")
        var lines = preview.additions.prefix(3).map { plan in
            let time = plan.startMinute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }
            let name = title(plan.item).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let short = name.count > 40 ? String(name.prefix(39)) + "…" : name
            return [plan.day, time, short].compactMap { $0 }.joined(separator: "  ")
        }
        if count > lines.count { lines.append("+\(count - lines.count)") }
        for (key, value) in [("planDuplicates", preview.duplicates), ("planConflicts", preview.conflicts),
                             ("planInactive", preview.inactive)] where value > 0 {
            lines.append("\(text(key)) · \(value)")
        }
        alert.informativeText = lines.joined(separator: "\n")
        if count > 0 {
            alert.addButton(withTitle: text("desktopPlannerConfirmAdd"))
            alert.addButton(withTitle: text("cancel")).keyEquivalent = "\u{1b}"
        } else {
            alert.addButton(withTitle: text("done"))
        }
        return alert
    }
}
