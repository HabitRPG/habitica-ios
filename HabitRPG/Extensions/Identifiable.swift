//
//  Identifiable.swift
//  Habitica
//
//  Created by Phillip Thelen on 30.09.25.
//  Copyright © 2025 HabitRPG Inc. All rights reserved.
//

import SwiftUI
import Habitica_Models

struct StableItem<Element, Key: Hashable> {
    let id: Key
    let element: Element
}

extension ForEach where Content: View {
    /// Use instead of `ForEach(realmObjects, id: \.id)`. SwiftUI re-reads ids during later lazy/async layout passes,
    /// and reading a property of a Realm object that was deleted in the meantime throws RLMException.
    /// This drops already-invalidated objects and snapshots the ids while the body is evaluated.
    init<Element, Key: Hashable>(realm data: [Element], id: (Element) -> Key, @ViewBuilder content: @escaping (Element) -> Content)
    where Data == [StableItem<Element, Key>], ID == Key {
        let items = data.compactMap { element -> StableItem<Element, Key>? in
            if (element as? BaseModelProtocol)?.isValid == false {
                return nil
            }
            return StableItem(id: id(element), element: element)
        }
        self.init(items, id: \.id) { content($0.element) }
    }
}
