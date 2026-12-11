//
//  StreamView.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "Moonlight-Swift.h"
#import "StreamConfiguration.h"

@protocol UserInteractionDelegate <NSObject>

- (void) userInteractionBegan;
- (void) userInteractionEnded;

@end

#if TARGET_OS_TV
@interface StreamView : UIView <X1KitMouseDelegate>
#else
@interface StreamView : UIView <X1KitMouseDelegate, UIPointerInteractionDelegate>
#endif

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig;
/// Artemis: finger touches go to the remote desktop controls (DesktopViewController) instead
/// of upstream's touch handlers, on-screen gamepad and three-finger keyboard. Mice and pens
/// stay with the StreamView; hardware keyboards go on to DesktopViewController.
- (void) useDesktopTouchHandler:(UIResponder*)handler;
/// Artemis: called with the pointer's position on the desktop (0–1) when a mouse moves it.
@property (nonatomic, copy) void (^pointerMoved)(CGPoint normalized);

#if !TARGET_OS_TV
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
#endif

@end
