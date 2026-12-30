// Copyright (c) 2026 LanDen Labs - Dennis Lang
import SwiftUI

/// A message in a sheet that the user can resize, unlike a system alert. All dialogs share one remembered size.
struct DialogView: View {
    let notice: Notice
    /// Title of the button that does something. Without one, there is only an OK button.
    var action: String?
    var perform: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @AppStorage("dialogWidth") private var width = 640.0
    @AppStorage("dialogHeight") private var height = 440.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(notice.title).font(.title3).bold()
            ScrollView {
                Text(notice.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))
            HStack {
                Spacer()
                if let action {
                    Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(action, role: .destructive) {
                        dismiss()
                        perform()
                    }
                } else {
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 400, idealWidth: width, maxWidth: .infinity, minHeight: 240, idealHeight: height, maxHeight: .infinity)
        .background(ResizableWindow(width: $width, height: $height))
    }
}

/// Makes the sheet's window resizable, gives it the remembered size, and saves the size after the user changes it.
private struct ResizableWindow: NSViewRepresentable {
    @Binding var width: Double
    @Binding var height: Double

    func makeNSView(context: Context) -> SizingView {
        let view = SizingView()
        view.size = NSSize(width: width, height: height)
        view.save = { size in
            width = size.width
            height = size.height
        }
        return view
    }

    func updateNSView(_ view: SizingView, context: Context) {}

    final class SizingView: NSView {
        var size = NSSize.zero
        var save: (NSSize) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            window.styleMask.insert(.resizable)
            // A size saved on a bigger screen must still fit.
            let screen = (window.sheetParent?.screen ?? window.screen ?? NSScreen.main)?.visibleFrame.size ?? size
            let fitting = NSSize(width: min(size.width, screen.width), height: min(size.height, screen.height))
            // SwiftUI sizes the sheet after this call, so set the size when it is done.
            DispatchQueue.main.async { [weak window] in window?.setContentSize(fitting) }
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didEndLiveResizeNotification, object: window)
        }

        @objc private func resized() {
            if let size = window?.contentView?.frame.size { save(size) }
        }
    }
}
