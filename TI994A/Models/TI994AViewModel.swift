//
//  TI994AViewModel.swift
//  TI994A
//
//  Created by Mike Riccio on 2/3/24.
//

import SwiftUI
import SpriteKit


class TI994AViewModel: RefreshableViewModel {
    static let shared = TI994AViewModel(windowId: .emulator)
    
    @Published var scene = VDPScene(vdp: TMS9918AVDP.shared)
        
    private var vdp = TMS9918AVDP.shared
    private var cru = TMS9901CRU.shared
        
    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)

    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        scene.refresh()
        let endTime = DispatchTime.now().uptimeNanoseconds
        
        let renderTimeNanoseconds = endTime - startTime
//        if (renderTimeNanoseconds > maxFrameTimeNanoseconds) {
//            print("Long render: \(renderTimeNanoseconds / NSEC_PER_MSEC)ms")
//        }
        
        objectWillChange.send()
    }
}


class VDPScene: SKScene {
    let screenBorder: CGFloat = 20
    
    private var vdp: TMS9918AVDP
    private var backgroundColorNumber: Int
    private var backgroundSprite: SKSpriteNode
    private var sprite: SKSpriteNode
    private var isScreenBlanked = false
    
    init(vdp: TMS9918AVDP) {
        self.vdp = vdp
        let screenSize = CGSize(width: vdp.screenSize.width * 2, height: vdp.screenSize.height * 2)
        let screenSizeWithBorder = CGSize(width: (vdp.screenSize.width + screenBorder) * 2, height: (vdp.screenSize.height + screenBorder) * 2)
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        backgroundSprite = SKSpriteNode(texture: vdp.getBlankScreenBufferTexture(), size: screenSizeWithBorder)
        sprite = SKSpriteNode(texture: vdp.getScreenBufferTexture(), size: screenSize)
        super.init(size: screenSizeWithBorder)

        anchorPoint = CGPoint(x: 0, y: 0)
        scaleMode = .aspectFit
        
        backgroundSprite.anchorPoint = CGPoint(x: 0, y: 0)
        backgroundSprite.position = CGPoint(x: 0, y: 0)
        addChild(backgroundSprite)

        sprite.anchorPoint = CGPoint(x: 0, y:0)
        sprite.position = CGPoint(x: screenBorder, y: screenBorder)
        sprite.zPosition = 1.0
        sprite.isHidden = true
        addChild(sprite)
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func refresh() {
        vdp.refresh()

        let backgroundColor = vdp.getBackgroundColorNumber()
        if (backgroundColor != backgroundColorNumber) {
            backgroundColorNumber = backgroundColor
            backgroundSprite.texture = vdp.getBlankScreenBufferTexture()
        }

        let blanked = vdp.isScreenBlanked()
        if (blanked != isScreenBlanked) {
            isScreenBlanked = blanked
            sprite.isHidden = blanked
        }

        if (!blanked) {
            if let texture = vdp.getScreenBufferTextureIfChaged() {
                sprite.texture = texture
            }
        }
    }
}
