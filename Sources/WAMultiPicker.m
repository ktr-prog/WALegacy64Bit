#import "WAMultiPicker.h"
#import "WAUI.h"

#define kCols 4

@implementation WAMultiPickerViewController {
  int _max;
  void (^_done)(NSArray *);
  ALAssetsLibrary *_lib;
  NSMutableArray *_assets;      // newest first
  NSMutableArray *_picked;      // selected ALAsset, in tap order
  UITableView *_table;
  UILabel *_hint;
}

- (id)initWithMax:(int)max completion:(void (^)(NSArray *))completion {
  self = [super init];
  if (self) { _max = max; _done = [completion copy]; _assets = [NSMutableArray array]; _picked = [NSMutableArray array]; self.title = WAT(@"Foto e video"); }
  return self;
}

- (void)loadView {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 460)]; v.backgroundColor = [UIColor blackColor];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; self.view = v;
  _table = [[UITableView alloc] initWithFrame:v.bounds style:UITableViewStylePlain];
  _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _table.backgroundColor = [UIColor blackColor]; _table.separatorStyle = UITableViewCellSeparatorStyleNone;
  _table.dataSource = self; _table.delegate = self; [v addSubview:_table];
  _hint = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, v.bounds.size.width - 40, 60)];
  _hint.autoresizingMask = UIViewAutoresizingFlexibleWidth; _hint.textAlignment = NSTextAlignmentCenter; _hint.numberOfLines = 3;
  _hint.textColor = [UIColor lightGrayColor]; _hint.backgroundColor = [UIColor clearColor]; _hint.font = [UIFont systemFontOfSize:15];
  _hint.text = WAT(@"Caricamento…"); [v addSubview:_hint];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:WAT(@"Annulla") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
  [self updateButton];
  [self load];
}

- (void)load {
  static ALAssetsLibrary *sLib = nil; if (!sLib) sLib = [[ALAssetsLibrary alloc] init];      // must outlive the picker: picked ALAssets stop working when their library is released
  _lib = sLib;
  [_lib enumerateGroupsWithTypes:ALAssetsGroupSavedPhotos usingBlock:^(ALAssetsGroup *g, BOOL *stop) {
    if (!g) {
      dispatch_async(dispatch_get_main_queue(), ^{ _hint.hidden = [_assets count] > 0; if (![_assets count]) _hint.text = WAT(@"Nessuna foto o video."); [_table reloadData]; });
      return;
    }
    [g setAssetsFilter:[ALAssetsFilter allAssets]];
    NSMutableArray *tmp = [NSMutableArray array];
    [g enumerateAssetsWithOptions:NSEnumerationReverse usingBlock:^(ALAsset *a, NSUInteger idx, BOOL *st) {
      if (a) { [tmp addObject:a]; if ([tmp count] >= 1500) *st = YES; }
    }];
    dispatch_async(dispatch_get_main_queue(), ^{ [_assets addObjectsFromArray:tmp]; _hint.hidden = YES; [_table reloadData]; });
    *stop = YES;
  } failureBlock:^(NSError *e) {
    dispatch_async(dispatch_get_main_queue(), ^{ _hint.text = WAT(@"Consenti l'accesso alle foto in Impostazioni → Privacy → Foto."); });
  }];
}

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)updateButton {
  NSString *t = [_picked count] ? [NSString stringWithFormat:WAT(@"Invia (%lu)"), (unsigned long)[_picked count]] : WAT(@"Invia");
  UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:t style:UIBarButtonItemStyleDone target:self action:@selector(send)];
  b.enabled = [_picked count] > 0; self.navigationItem.rightBarButtonItem = b;
}
- (void)send {
  NSArray *r = [_picked copy]; void (^cb)(NSArray *) = _done;
  [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(r); }];
}

- (CGFloat)cell { return floorf((_table.bounds.size.width - (kCols + 1) * 2) / kCols); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return ([_assets count] + kCols - 1) / kCols; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip { return [self cell] + 2; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"g"];
  CGFloat s = [self cell]; int k;
  if (!c) {
    c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"g"];
    c.backgroundColor = [UIColor blackColor]; c.selectionStyle = UITableViewCellSelectionStyleNone;
    for (k = 0; k < kCols; k++) {
      UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = 100 + k; b.clipsToBounds = YES; b.imageView.contentMode = UIViewContentModeScaleAspectFill;
      [b addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
      UIView *dim = [[UIView alloc] init]; dim.tag = 1; dim.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45]; dim.userInteractionEnabled = NO; [b addSubview:dim];
      UILabel *ck = [[UILabel alloc] init]; ck.tag = 2; ck.textAlignment = NSTextAlignmentCenter; ck.font = [UIFont boldSystemFontOfSize:13]; ck.textColor = [UIColor whiteColor];
      ck.backgroundColor = WA_RGB(30, 120, 220); ck.layer.cornerRadius = 11; ck.layer.borderWidth = 2; ck.layer.borderColor = [[UIColor whiteColor] CGColor]; ck.userInteractionEnabled = NO; [b addSubview:ck];
      UILabel *du = [[UILabel alloc] init]; du.tag = 3; du.font = [UIFont boldSystemFontOfSize:11]; du.textColor = [UIColor whiteColor]; du.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; du.textAlignment = NSTextAlignmentRight; du.userInteractionEnabled = NO; [b addSubview:du];
      [c.contentView addSubview:b];
    }
  }
  for (k = 0; k < kCols; k++) {
    UIButton *b = (UIButton *)[c.contentView viewWithTag:100 + k];
    NSUInteger idx = (NSUInteger)ip.row * kCols + k;
    b.frame = CGRectMake(2 + k * (s + 2), 2, s, s);
    if (idx >= [_assets count]) { b.hidden = YES; continue; }
    b.hidden = NO;
    ALAsset *a = [_assets objectAtIndex:idx];
    [b setImage:[UIImage imageWithCGImage:[a thumbnail]] forState:UIControlStateNormal];
    b.accessibilityValue = [NSString stringWithFormat:@"%lu", (unsigned long)idx];
    NSUInteger pos = [_picked indexOfObject:a];
    UIView *dim = [b viewWithTag:1]; UILabel *ck = (UILabel *)[b viewWithTag:2], *du = (UILabel *)[b viewWithTag:3];
    dim.frame = b.bounds; dim.hidden = (pos == NSNotFound);
    ck.frame = CGRectMake(s - 27, 5, 22, 22); ck.hidden = (pos == NSNotFound); ck.text = pos == NSNotFound ? @"" : [NSString stringWithFormat:@"%lu", (unsigned long)pos + 1];
    BOOL vid = [[a valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
    du.hidden = !vid;
    if (vid) { int secs = (int)[[a valueForProperty:ALAssetPropertyDuration] doubleValue]; du.text = [NSString stringWithFormat:@"▶ %d:%02d ", secs / 60, secs % 60]; du.frame = CGRectMake(0, s - 16, s, 16); }
  }
  return c;
}

- (void)tap:(UIButton *)b {
  NSUInteger idx = (NSUInteger)[b.accessibilityValue integerValue];
  if (idx >= [_assets count]) return;
  ALAsset *a = [_assets objectAtIndex:idx];
  NSUInteger pos = [_picked indexOfObject:a];
  if (pos != NSNotFound) [_picked removeObjectAtIndex:pos];
  else if ((int)[_picked count] < _max) [_picked addObject:a];
  else { [WAUI alert:[NSString stringWithFormat:WAT(@"Puoi selezionare al massimo %d elementi."), _max]]; return; }
  [self updateButton];
  [_table reloadData];                   // numbers of the others may shift
}
@end
