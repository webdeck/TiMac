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
    
    #if false
    @Published var scene = VDPScene(vdp: TMS9918AVDP.shared)
    #endif
    @Published var backgroundImage: Image
    @Published var screenImage: Image
    @Published var isScreenVisible: Bool
    
    private var vdp = TMS9918AVDP.shared
    private var backgroundColorNumber: Int

    private let maxFrameTimeNanoseconds = dispatch_time_t(16_666_666)
    private var timingStats = TMS9918ATimingStats()

    
    override init(windowId: AppWindowId) {
        backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
        screenImage = Image(nsImage: vdp.getScreenBitmap().image!)
        isScreenVisible = !vdp.isScreenBlanked()
        backgroundColorNumber = vdp.getBackgroundColorNumber()
        super.init(windowId: windowId)
    }
    
    override func refresh() {
        let startTime = DispatchTime.now().uptimeNanoseconds
        #if false
        scene.refresh()
        #endif
        
        vdp.refresh()

        let backgroundColor = vdp.getBackgroundColorNumber()
        if (backgroundColor != backgroundColorNumber) {
            backgroundColorNumber = backgroundColor
            backgroundImage = Image(nsImage: vdp.getBlankScreenBitmap().image!)
        }

        let visible = !vdp.isScreenBlanked()
        if (visible != isScreenVisible) {
            isScreenVisible = visible
        }

        if (visible) {
            if let bitmap = vdp.getScreenBitmapIfChanged() {
                screenImage = Image(nsImage: bitmap.image!)
            }
        }

        let endTime = DispatchTime.now().uptimeNanoseconds
        
        let renderTimeNanoseconds = endTime - startTime
        
        timingStats.totalFrameTime += Int(renderTimeNanoseconds)
        timingStats.frameCount += 1

        if (renderTimeNanoseconds > maxFrameTimeNanoseconds) {
            timingStats.slowFrames += 1
//            print("Long render: \(renderTimeNanoseconds / NSEC_PER_MSEC)ms")
        }
        
        //objectWillChange.send()
    }
    
    
    func getAndResetTimingStats() -> TMS9918ATimingStats {
        let stats = timingStats
        timingStats = TMS9918ATimingStats()
        return stats
    }
}

#if false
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
        backgroundSprite.blendMode = .replace
        backgroundSprite.zPosition = -1
        addChild(backgroundSprite)

        sprite.anchorPoint = CGPoint(x: 0, y:0)
        sprite.position = CGPoint(x: screenBorder, y: screenBorder)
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
#endif
