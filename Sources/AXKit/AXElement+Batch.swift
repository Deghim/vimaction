// SPDX-License-Identifier: GPL-3.0-only

import ApplicationServices
import VimactionCore

extension AXElement {
    /// Reads several attributes in one cross-process request.
    /// The result has one entry per requested attribute; missing or failed ones are nil.
    public func values(of attributes: [String]) -> [CFTypeRef?] {
        var result: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            raw, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &result
        )
        guard error == .success, let values = result as? [AnyObject], values.count == attributes.count else {
            return [CFTypeRef?](repeating: nil, count: attributes.count)
        }
        return values.map { value in
            // A failed attribute comes back as an AXValue that wraps the error code.
            if CFGetTypeID(value) == AXValueGetTypeID(),
                AXValueGetType(unsafeDowncast(value, to: AXValue.self)) == .axError
            {
                return nil
            }
            if CFGetTypeID(value) == CFNullGetTypeID() { return nil }
            return value
        }
    }

    public func actionNames() -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(raw, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    public func parameterizedAttributeNames() -> [String] {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(raw, &names) == .success else { return [] }
        return names as? [String] ?? []
    }

    public func parameterizedValue(of attribute: String, parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(raw, attribute as CFString, parameter, &value) == .success else {
            return nil
        }
        return value
    }

    /// Sets a boolean attribute. Returns whether the application accepted it.
    @discardableResult
    public func setBool(_ value: Bool, for attribute: String) -> Bool {
        AXUIElementSetAttributeValue(raw, attribute as CFString, value as CFBoolean) == .success
    }

    /// Performs the click through accessibility. False when the mouse has to do it instead.
    /// Blocking; call it off the main thread.
    public func perform(_ click: ClickAction) -> Bool {
        let action: String
        switch click {
        case .left: action = kAXPressAction
        case .right: action = kAXShowMenuAction
        case .double, .commandLeft: return false
        }
        setMessagingTimeout(seconds: 0.5)
        guard actionNames().contains(action) else { return false }
        let error = AXUIElementPerformAction(raw, action as CFString)
        // After a timeout the application may still act on it, so it is never clicked again.
        return error == .success || error == .cannotComplete
    }

    /// Whether the element no longer exists. A slow application does not count as gone.
    /// Blocking; call it off the main thread.
    public var isGone: Bool {
        setMessagingTimeout(seconds: 0.5)
        do {
            _ = try role()
            return false
        } catch let failure as AXFailure {
            return failure.code == AXError.invalidUIElement.rawValue
        } catch {
            return false
        }
    }

    /// Where the element is now. Nil when it has no frame. Blocking; call it off the main thread.
    public var currentFrame: CGRect? {
        setMessagingTimeout(seconds: 0.5)
        let read = values(of: [kAXPositionAttribute, kAXSizeAttribute])
        return AXDecode.frame(position: read[0], size: read[1])
    }

    /// Where the window that holds the element is now. The elements of open and save panels
    /// do not name their window, so it is then looked for among their parents.
    /// Blocking, and only for the moment of a click; call it off the main thread.
    public var windowFrame: CGRect? {
        setMessagingTimeout(seconds: 0.5)
        do {
            // An error other than "no value" is not an answer, so nothing is looked for then.
            if let window = try element(of: kAXWindowAttribute) { return window.currentFrame }
            let window = try Ancestors.first(
                above: self, limit: TreeRecord<Int>.maximumDepth,
                parent: { try $0.element(of: kAXParentAttribute) },
                matches: { [kAXWindowRole, kAXSheetRole, kAXDrawerRole].contains(try $0.role() ?? "") })
            return window?.currentFrame
        } catch {
            return nil
        }
    }
}

/// Decoders for the raw values returned by accessibility requests.
enum AXDecode {
    static func point(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    static func size(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }

    static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let origin = point(position), let size = self.size(size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func elements(_ value: CFTypeRef?) -> [AXElement] {
        guard let array = value as? [AnyObject] else { return [] }
        return
            array
            .filter { CFGetTypeID($0) == AXUIElementGetTypeID() }
            .map { AXElement(unsafeDowncast($0, to: AXUIElement.self)) }
    }

    /// Joins the textual attributes into the text that identifies an element.
    static func searchText(_ values: [CFTypeRef?]) -> String {
        values
            .compactMap { $0 as? String }
            .map { String($0.prefix(100)) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
