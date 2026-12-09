#import <UIKit/UIKit.h>
#import <AssetsLibrary/AssetsLibrary.h>

// Photo/video picker that allows selecting many items at once (iOS 6's own picker takes one).
@interface WAMultiPickerViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>
- (id)initWithMax:(int)max completion:(void (^)(NSArray *assets))completion;     // assets: ALAsset, in the order they were tapped
@end
