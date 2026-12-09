#import "WAEmoji.h"

static NSString *CP(uint32_t cp) {
  return [[NSString alloc] initWithBytes:&cp length:4 encoding:NSUTF32LittleEndianStringEncoding];
}
static void AddRange(NSMutableArray *a, uint32_t from, uint32_t to) { uint32_t c; for (c = from; c <= to; c++) { NSString *s = CP(c); if (s) [a addObject:s]; } }
static void AddList(NSMutableArray *a, const uint32_t *l, int n) { int i; for (i = 0; i < n; i++) { NSString *s = CP(l[i]); if (s) [a addObject:s]; } }

// Only code points that the iOS 6 Apple Color Emoji font ships (Unicode 6.0 set).
static NSArray *Categories(void) {
  static NSArray *cats = nil; if (cats) return cats;
  NSMutableArray *faces = [NSMutableArray array]; AddRange(faces, 0x1F601, 0x1F64F);
  NSMutableArray *people = [NSMutableArray array]; AddRange(people, 0x1F440, 0x1F44F); AddRange(people, 0x1F450, 0x1F4AB);
  { const uint32_t x[] = {0x270A, 0x270B, 0x270C, 0x261D, 0x2764, 0x1F6B6, 0x1F6B9, 0x1F6BA}; AddList(people, x, 8); }
  NSMutableArray *nature = [NSMutableArray array]; AddRange(nature, 0x1F300, 0x1F320); AddRange(nature, 0x1F330, 0x1F335); AddRange(nature, 0x1F337, 0x1F37C);
  { const uint32_t x[] = {0x2600, 0x2601, 0x2614, 0x26A1, 0x2744, 0x26C4, 0x2728, 0x2B50}; AddList(nature, x, 8); }
  NSMutableArray *fun = [NSMutableArray array]; AddRange(fun, 0x1F380, 0x1F393); AddRange(fun, 0x1F3A0, 0x1F3C4); AddRange(fun, 0x1F3C6, 0x1F3CA);
  { const uint32_t x[] = {0x26BD, 0x26BE, 0x26F3}; AddList(fun, x, 3); }
  NSMutableArray *objs = [NSMutableArray array]; AddRange(objs, 0x1F4A1, 0x1F4FC); AddRange(objs, 0x1F500, 0x1F52B);
  NSMutableArray *travel = [NSMutableArray array]; AddRange(travel, 0x1F680, 0x1F6C5); AddRange(travel, 0x1F3E0, 0x1F3F0);
  NSMutableArray *syms = [NSMutableArray array]; AddRange(syms, 0x1F4AC, 0x1F4AF);
  { const uint32_t x[] = {0x2764, 0x1F493, 0x1F494, 0x1F495, 0x1F496, 0x1F497, 0x1F498, 0x1F499, 0x1F49A, 0x1F49B, 0x1F49C, 0x2705, 0x274C, 0x2753, 0x2757, 0x2795, 0x2796, 0x2716, 0x2714, 0x27B0, 0x2122, 0x00A9, 0x00AE, 0x2194, 0x2B06, 0x2B07, 0x27A1, 0x2B05}; AddList(syms, x, 28); }
  cats = [NSArray arrayWithObjects:faces, people, nature, fun, objs, travel, syms, nil];
  return cats;
}
static NSString *const kRecentsKey = @"WAEmojiRecents";

@interface WAEmojiPanel () <UIScrollViewDelegate>
@end

@implementation WAEmojiPanel {
  UIScrollView *_grid;
  UIView *_tabs;
  NSMutableArray *_tabButtons;
  int _cat;
  CGFloat _w;
}
@synthesize delegate;

- (NSArray *)itemsForCategory:(int)c {
  if (c == 0) {
    NSArray *r = nil;
    r = [[NSUserDefaults standardUserDefaults] arrayForKey:kRecentsKey];
    return [r count] ? r : [NSArray array];
  }
  return [Categories() objectAtIndex:c - 1];
}

- (id)initWithWidth:(CGFloat)w {
  CGFloat h = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad ? 264 : 216;
  self = [super initWithFrame:CGRectMake(0, 0, w, h)];
  if (self) {
    _w = w; _cat = 1;
    self.backgroundColor = [UIColor colorWithRed:0.82 green:0.84 blue:0.87 alpha:1];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _grid = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, w, h - 40)];
    _grid.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _grid.pagingEnabled = NO; _grid.alwaysBounceVertical = YES; _grid.showsHorizontalScrollIndicator = NO;
    [self addSubview:_grid];
    _tabs = [[UIView alloc] initWithFrame:CGRectMake(0, h - 40, w, 40)];
    _tabs.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _tabs.backgroundColor = [UIColor colorWithRed:0.66 green:0.69 blue:0.74 alpha:1];
    [self addSubview:_tabs];
    _tabButtons = [NSMutableArray array];
    const uint32_t icons[8] = {0x1F551, 0x1F604, 0x1F44D, 0x1F33B, 0x1F3C0, 0x1F4A1, 0x1F697, 0x2764};
    int i;
    for (i = 0; i < 8; i++) {
      UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
      b.tag = i; b.titleLabel.font = [UIFont systemFontOfSize:20];
      [b setTitle:CP(icons[i]) forState:UIControlStateNormal];
      [b addTarget:self action:@selector(tab:) forControlEvents:UIControlEventTouchUpInside];
      [_tabs addSubview:b]; [_tabButtons addObject:b];
    }
    UIButton *del = [UIButton buttonWithType:UIButtonTypeCustom];
    del.tag = 99; [del setTitle:@"⌫" forState:UIControlStateNormal]; del.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    [del setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [del addTarget:self action:@selector(del) forControlEvents:UIControlEventTouchUpInside];
    del.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [_tabs addSubview:del];
    [self reloadGrid];
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  _tabs.frame = CGRectMake(0, h - 40, w, 40);
  CGFloat bw = (w - 50) / 8; int i;
  for (i = 0; i < 8; i++) { UIButton *b = [_tabButtons objectAtIndex:i]; b.frame = CGRectMake(i * bw, 0, bw, 40); b.backgroundColor = (i == _cat) ? [UIColor colorWithWhite:1 alpha:0.35] : [UIColor clearColor]; }
  UIView *del = [_tabs viewWithTag:99]; del.frame = CGRectMake(w - 50, 0, 50, 40);
  if (fabs(_w - w) > 1) { _w = w; [self reloadGrid]; }
}

- (void)tab:(UIButton *)b { _cat = (int)b.tag; [self reloadGrid]; [self setNeedsLayout]; }
- (void)del { [self.delegate emojiPanelDidDelete:self]; }

- (void)reloadGrid {
  [[_grid subviews] makeObjectsPerformSelector:@selector(removeFromSuperview)];
  NSArray *items = [self itemsForCategory:_cat];
  CGFloat w = self.bounds.size.width > 0 ? self.bounds.size.width : _w;
  int cols = (int)(w / 44); if (cols < 5) cols = 5; CGFloat cell = w / cols;
  NSUInteger i;
  for (i = 0; i < [items count]; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake((i % cols) * cell, (i / cols) * 44, cell, 44);
    b.titleLabel.font = [UIFont systemFontOfSize:28];
    [b setTitle:[items objectAtIndex:i] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
    [_grid addSubview:b];
  }
  if (![items count]) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 60, w, 30)];
    l.text = @"Nessuna emoji recente"; l.textAlignment = NSTextAlignmentCenter; l.backgroundColor = [UIColor clearColor]; l.textColor = [UIColor grayColor];
    [_grid addSubview:l];
  }
  _grid.contentSize = CGSizeMake(w, ceil((double)[items count] / cols) * 44 + 4);
  _grid.contentOffset = CGPointZero;
}

- (void)pick:(UIButton *)b {
  NSString *e = [b titleForState:UIControlStateNormal];
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  NSMutableArray *r = [NSMutableArray arrayWithArray:[d arrayForKey:kRecentsKey]];
  [r removeObject:e]; [r insertObject:e atIndex:0]; while ([r count] > 32) [r removeLastObject];
  [d setObject:r forKey:kRecentsKey];
  [self.delegate emojiPanel:self didPick:e];
}
@end
