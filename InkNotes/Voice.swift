import AppKit

/// Use the standard Edit > Start Dictation command. The system owns audio,
/// transcription, language switching and insertion at the current selection.
@MainActor enum SystemDictation {
    static func start(in window:NSWindow)->Bool {
        guard NSApp.keyWindow === window,let input=window.firstResponder as? NSTextView,
              input.isEditable,!input.isFieldEditor || input.window === window else{return false}
        let action=NSSelectorFromString("startDictation:")
        // AppKit may assign a dedicated target to the dynamically inserted item.
        let edit=NSApp.mainMenu?.items.compactMap(\.submenu).first{menu in
            menu.items.contains{$0.action == #selector(NSText.paste(_:)) || $0.action == action}
        }
        edit?.update()
        if let item=edit?.items.first(where:{$0.action == action}) {
            guard item.isEnabled else{return false}
            return NSApp.sendAction(action,to:item.target,from:item)
        }
        return NSApp.sendAction(action,to:nil,from:input)
    }
    static func settings(){
        if let url=URL(string:"x-apple.systempreferences:com.apple.Keyboard-Settings.extension"){
            NSWorkspace.shared.open(url)
        }
    }
}
