#import <UIKit/UIKit.h>

// Full-screen setup flow: real QR code -> Signing In... -> Syncing -> system push prompt.
// Pairing runs over SocketManager (legacy Web handshake): the QR encodes  ref,publicKey,clientId ;
// when the phone answers, the session keys are derived (Curve25519 + HKDF + AES) and stored in the
// Keychain through WASession. Replaces PairingViewController.
@interface QRPairingViewController : UIViewController
@end
