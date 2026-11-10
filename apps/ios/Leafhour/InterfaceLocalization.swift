import Foundation
import LeafhourCore

/// Localize declared interface copy only. Content is passed straight to Text.
func L(_ value: InterfaceText) -> String { InterfaceCopy.text(value) }
