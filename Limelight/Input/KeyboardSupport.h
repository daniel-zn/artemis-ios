//
//  KeyboardSupport.h
//  Moonlight
//
//  Created by Diego Waxemberg on 8/25/18.
//  Copyright © 2018 Moonlight Game Streaming Project. All rights reserved.
//

#import <Foundation/Foundation.h>

@interface KeyboardSupport : NSObject

struct KeyEvent {
    u_short keycode;
    u_short modifierKeycode;
    u_char modifier;
};

/// A hardware key's Windows virtual-key code (0: no such key on the PC). Extended: the PC must
/// get it as an extended key (MODIFIER_EXTENDED), the keypad's Enter.
+ (short)virtualKeyForKey:(UIKey*)key extended:(BOOL*)extended API_AVAILABLE(ios(13.4));
+ (struct KeyEvent) translateKeyEvent:(unichar) inputChar withModifierFlags:(UIKeyModifierFlags)modifierFlags;

@end
