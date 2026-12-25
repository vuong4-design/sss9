#import <UIKit/UIKit.h>
#import "History.h"

typedef void (^S9Export)(NSData *data, NSString *name);
void S9ShowHistory(UIViewController *presenter, S9History *history, S9Export exportReport);
