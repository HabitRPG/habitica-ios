//
//  MountBottomSheetView.swift
//  Habitica
//
//  Created by Phillip Thelen on 18.09.23.
//  Copyright © 2023 HabitRPG Inc. All rights reserved.
//

import SwiftUI
import Habitica_Models
import Kingfisher

struct MountView: View {
    var mount: AnimalProtocol
    
    var body: some View {
        ZStack {
            PixelArtView(name: "Mount_Body_\(mount.key ?? "")")
            PixelArtView(name: "Mount_Head_\(mount.key ?? "")")
        }.frame(width: 72, height: 72)
    }
}

struct MountBottomSheetView: View, Dismissable {
    var dismisser: Dismisser = Dismisser()

    let mount: MountProtocol
    let owned: Bool
    let isCurrentMount: Bool
    let onEquip: () -> Void
    
    var body: some View {
        if mount.isValid {
            sheet
        } else {
            Color.clear.onAppear { dismisser.dismiss() }
        }
    }

    @ViewBuilder
    private var sheet: some View {
        let theme = ThemeService.shared.theme
            
        BottomSheetView(dismisser: dismisser, title: Text(mount.text ?? ""), content: VStack(spacing: 16) {
            StableBackgroundView(content: MountView(mount: mount).padding(.top, 30), animateFlying: false)
                .clipShape(.rect(cornerRadius: UIConstants.largeCornerRadius))
            HabiticaButtonUI(label: Text(L10n.share).foregroundStyle(Color(theme.primaryTextColor)), color: Color(theme.offsetBackgroundColor)) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    SharingManager.share(mount: mount)
                }
                dismisser.dismiss()
            }
            if owned {
                HabiticaButtonUI(label: Text(isCurrentMount ? L10n.unequip : L10n.equip), color: Color(theme.fixedTintColor)) {
                    onEquip()
                    dismisser.dismiss()
                }
            }
        }
        )
    }
}

#Preview {
        return MountBottomSheetView(mount: PreviewMount(egg: "BearCub", potion: "Base", type: "drop", text: "Base Bear Cub"), owned: true, isCurrentMount: false, onEquip: {})
}

class PreviewMount: MountProtocol {
    init(egg: String, potion: String, type: String? = nil, text: String? = nil) {
        self.key = "\(egg)-\(potion)"
        self.egg = egg
        self.potion = potion
        self.type = type
        self.text = text
    }
    
    var key: String?
    var egg: String?
    var potion: String?
    var type: String?
    var text: String?
    var isValid: Bool = true
    var isManaged: Bool = true
    
}
