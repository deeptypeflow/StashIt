#import "SIRootController.h"
#import <QuartzCore/QuartzCore.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>

#define L(key) NSLocalizedString(key, nil)
#define HEADER_H 88.0f

static NSString *SIRunHelper(NSArray *args) {
    int fds[2];
    if (pipe(fds) != 0)
        return nil;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&fa, fds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&fa, fds[0]);
    posix_spawn_file_actions_addclose(&fa, fds[1]);

    const char *argv[8];
    int n = 0;
    argv[n++] = "/usr/libexec/stashit-helper";
    NSUInteger count = [args count];
    if (count > 6)
        count = 6;
    for (NSUInteger i = 0; i < count; i++)
        argv[n++] = [[args objectAtIndex:i] UTF8String];
    argv[n] = NULL;

    pid_t pid = 0;
    /* clean environment: no DYLD_* from SpringBoard/Substrate, so the setuid helper stays silent */
    char *envp[] = { "PATH=/usr/bin:/bin:/usr/sbin:/sbin", NULL };
    int rc = posix_spawn(&pid, argv[0], &fa, NULL, (char *const *)argv, envp);
    posix_spawn_file_actions_destroy(&fa);
    close(fds[1]);
    if (rc != 0) {
        close(fds[0]);
        return nil;
    }
    NSMutableData *data = [NSMutableData data];
    char buf[4096];
    ssize_t r;
    while ((r = read(fds[0], buf, sizeof(buf))) > 0)
        [data appendBytes:buf length:(NSUInteger)r];
    close(fds[0]);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
}

static NSString *SIFormatBytes(uint64_t b) {
    if (b >= 1024ULL * 1024ULL * 1024ULL)
        return [NSString stringWithFormat:@"%.2f %@", (double)b / (1024.0 * 1024.0 * 1024.0), L(@"UNIT_GB")];
    if (b >= 1024ULL * 1024ULL)
        return [NSString stringWithFormat:@"%.1f %@", (double)b / (1024.0 * 1024.0), L(@"UNIT_MB")];
    return [NSString stringWithFormat:@"%llu %@", (unsigned long long)(b / 1024ULL), L(@"UNIT_KB")];
}

static NSString *SIFormatMB(uint64_t b) {
    return [NSString stringWithFormat:@"%.0f %@", (double)b / (1024.0 * 1024.0), L(@"UNIT_MB")];
}

static NSString *SITitleForId(NSString *ident) {
    NSString *key = nil;
    if ([ident isEqualToString:@"applications"]) key = @"T_APPLICATIONS";
    else if ([ident isEqualToString:@"usrshare"]) key = @"T_USRSHARE";
    else if ([ident isEqualToString:@"wallpaper"]) key = @"T_WALLPAPER";
    else if ([ident isEqualToString:@"livepapers"]) key = @"T_LIVEPAPERS";
    else if ([ident isEqualToString:@"ringtones"]) key = @"T_RINGTONES";
    else if ([ident isEqualToString:@"fonts"]) key = @"T_FONTS";
    else if ([ident isEqualToString:@"fonts_sys"]) key = @"T_FONTS";
    else if ([ident isEqualToString:@"uisounds"]) key = @"T_UISOUNDS";
    else if ([ident isEqualToString:@"libraryaudio"]) key = @"T_LIBRARYAUDIO";
    else if ([ident isEqualToString:@"textinput"]) key = @"T_TEXTINPUT";
    else if ([ident isEqualToString:@"linguistic"]) key = @"T_LINGUISTIC";
    else if ([ident isEqualToString:@"dictionaries"]) key = @"T_DICTIONARIES";
    else if ([ident isEqualToString:@"assistant"]) key = @"T_ASSISTANT";
    else if ([ident isEqualToString:@"preinstalled"]) key = @"T_PREINSTALLED";
    else if ([ident isEqualToString:@"keyboardlayouts"]) key = @"T_KEYBOARDLAYOUTS";
    else if ([ident isEqualToString:@"springboardplugins"]) key = @"T_SPRINGBOARDPLUGINS";
    else if ([ident isEqualToString:@"prefpanes"]) key = @"T_PREFPANES";
    else if ([ident isEqualToString:@"weeapps"]) key = @"T_WEEAPPS";
    else if ([ident isEqualToString:@"accessibility"]) key = @"T_ACCESSIBILITY";
    else if ([ident isEqualToString:@"screenreader"]) key = @"T_SCREENREADER";
    else if ([ident isEqualToString:@"syncbundles"]) key = @"T_SYNCBUNDLES";
    else if ([ident isEqualToString:@"bulletin"]) key = @"T_BULLETIN";
    else if ([ident isEqualToString:@"setupassistant"]) key = @"T_SETUPASSISTANT";
    else if ([ident isEqualToString:@"regionfeatures"]) key = @"T_REGIONFEATURES";
    else if ([ident isEqualToString:@"socialservices"]) key = @"T_SOCIALSERVICES";
    else if ([ident isEqualToString:@"voiceservices"]) key = @"T_VOICESERVICES";
    else if ([ident isEqualToString:@"appsupport"]) key = @"T_APPSUPPORT";
    return key ? L(key) : ident;
}

static NSString *SISectionTitle(NSString *group) {
    if ([group isEqualToString:@"media"]) return L(@"SECTION_MEDIA");
    if ([group isEqualToString:@"lang"]) return L(@"SECTION_LANG");
    if ([group isEqualToString:@"system"]) return L(@"SECTION_SYSTEM");
    return group;
}

@interface SIRootController () {
    UITableView *_tableView;
    UIView *_headerView;
    UILabel *_freeLabel;
    UIProgressView *_progressView;
    UILabel *_estimateLabel;
    NSMutableArray *_items;
    NSMutableArray *_sections;
    NSMutableArray *_sectionGroups;
    UIBarButtonItem *_applyItem;
    UIProgressView *_hudProgress;
    NSTimer *_hudTimer;
    NSString *_hudBaseText;
    NSInteger _hudMode; /* 0 none, 1 loading list, 2 apply */
    uint64_t _applyBase;
    uint64_t _applyOpBytes;
    uint64_t _applyOverall;
    uint64_t _rootFree;
    uint64_t _rootTotal;
    BOOL _busy;
    BOOL _fresh;
    BOOL _ios7;
    BOOL _helperMissingShown;
}
@end

@implementation SIRootController

- (void)viewDidLoad {
    [super viewDidLoad];
    /* iOS 7+: keep the pre-iOS 7 layout (content below the navigation bar, no automatic inset magic).
     * Set through KVC because the iOS 6 SDK headers do not declare these properties. */
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        [self setValue:[NSNumber numberWithInteger:0] forKey:@"edgesForExtendedLayout"]; /* UIRectEdgeNone */
        [self setValue:[NSNumber numberWithBool:NO] forKey:@"extendedLayoutIncludesOpaqueBars"];
        [self setValue:[NSNumber numberWithBool:NO] forKey:@"automaticallyAdjustsScrollViewInsets"];
    }
    self.title = L(@"S_TITLE");
    _items = [[NSMutableArray alloc] init];
    _sections = [[NSMutableArray alloc] init];
    _sectionGroups = [[NSMutableArray alloc] init];

    CGFloat w = self.view.bounds.size.width;
    if (w < 100)
        w = 320;
    CGFloat h = self.view.bounds.size.height;
    /* Styling per iOS generation:
     *   5.x  - native grouped pattern color works on plain views;
     *   6.x  - that pattern draws black outside a table, so the header gets an empty
     *          grouped table view as its background;
     *   7+   - flat iOS 7 look: #EFEFF4 page/header, hairline separator, native flat
     *          grouped list and a thin tinted progress bar. */
    float sysver = [[[UIDevice currentDevice] systemVersion] floatValue];
    BOOL ios5 = (sysver < 6.0f);
    _ios7 = (sysver >= 7.0f);
    UIColor *flatBg = [UIColor colorWithRed:0.937f green:0.937f blue:0.957f alpha:1.0f];
    if (_ios7) {
        self.view.backgroundColor = flatBg;
    } else if (ios5) {
        self.view.backgroundColor = [UIColor groupTableViewBackgroundColor];
    } else {
        self.view.backgroundColor = [UIColor blackColor];
    }

    _headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, HEADER_H)];
    _headerView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    if (_ios7) {
        _headerView.backgroundColor = flatBg;
    } else if (ios5) {
        _headerView.backgroundColor = [UIColor groupTableViewBackgroundColor];
    } else {
        _headerView.backgroundColor = [UIColor clearColor];
        UITableView *bgTable = [[UITableView alloc] initWithFrame:_headerView.bounds style:UITableViewStyleGrouped];
        bgTable.userInteractionEnabled = NO;
        bgTable.scrollEnabled = NO;
        bgTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        bgTable.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_headerView addSubview:bgTable];
        [bgTable release];
    }

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, _ios7 ? 8 : 5, w - 28, _ios7 ? 16 : 20)];
    title.font = _ios7 ? [UIFont systemFontOfSize:12] : [UIFont boldSystemFontOfSize:14];
    title.textColor = _ios7 ? [UIColor colorWithWhite:0.42f alpha:1.0f] : [UIColor blackColor];
    title.backgroundColor = [UIColor clearColor];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = L(@"SYSTEM_PARTITION");
    [_headerView addSubview:title];
    [title release];

    _freeLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 24, w - 28, _ios7 ? 20 : 18)];
    _freeLabel.font = _ios7 ? [UIFont systemFontOfSize:15] : [UIFont systemFontOfSize:12];
    _freeLabel.textColor = _ios7 ? [UIColor blackColor] : [UIColor darkGrayColor];
    _freeLabel.backgroundColor = [UIColor clearColor];
    _freeLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _freeLabel.adjustsFontSizeToFitWidth = YES;
    _freeLabel.minimumFontSize = 10.0f;
    [_headerView addSubview:_freeLabel];

    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progressView.frame = _ios7 ? CGRectMake(14, 51, w - 28, 4) : CGRectMake(14, 47, w - 28, 9);
    _progressView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    if (_ios7) {
        if ([_progressView respondsToSelector:@selector(setTrackTintColor:)]) {
            [_progressView setValue:[UIColor colorWithWhite:0.82f alpha:1.0f] forKey:@"trackTintColor"];
            [_progressView setValue:[UIColor colorWithRed:0.0f green:0.478f blue:1.0f alpha:1.0f] forKey:@"progressTintColor"];
        }
    }
    [_headerView addSubview:_progressView];

    _estimateLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 60, w - 28, _ios7 ? 18 : 19)];
    _estimateLabel.font = _ios7 ? [UIFont systemFontOfSize:13] : [UIFont boldSystemFontOfSize:12];
    _estimateLabel.backgroundColor = [UIColor clearColor];
    _estimateLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _estimateLabel.adjustsFontSizeToFitWidth = YES;
    _estimateLabel.minimumFontSize = 9.0f;
    _estimateLabel.lineBreakMode = UILineBreakModeTailTruncation;
    [_headerView addSubview:_estimateLabel];

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, HEADER_H - 1, w, 1)];
    line.backgroundColor = _ios7 ? [UIColor colorWithWhite:0.78f alpha:1.0f] : [UIColor colorWithWhite:0.45f alpha:0.55f];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_headerView addSubview:line];
    [line release];

    [self.view addSubview:_headerView];

    _tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, HEADER_H, w, h - HEADER_H)
                                             style:UITableViewStyleGrouped];
    _tableView.delegate = self;
    _tableView.dataSource = self;
    _tableView.rowHeight = _ios7 ? 66 : 62;
    _tableView.backgroundColor = [UIColor clearColor];
    if (_ios7)
        _tableView.separatorColor = [UIColor colorWithWhite:0.78f alpha:1.0f];
    _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_tableView];

    UIBarButtonItem *refresh = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                             target:self
                                                                             action:@selector(refreshTapped)];
    self.navigationItem.leftBarButtonItem = refresh;
    [refresh release];

    _applyItem = [[UIBarButtonItem alloc] initWithTitle:L(@"APPLY")
                                                  style:UIBarButtonItemStyleDone
                                                 target:self
                                                 action:@selector(applyTapped)];
    _applyItem.enabled = NO;
    self.navigationItem.rightBarButtonItem = _applyItem;

    [self reloadData];
}

- (void)viewDidUnload {
    [_tableView release];
    _tableView = nil;
    [_headerView release];
    _headerView = nil;
    [_freeLabel release];
    _freeLabel = nil;
    [_progressView release];
    _progressView = nil;
    [_estimateLabel release];
    _estimateLabel = nil;
    [super viewDidUnload];
}

- (void)dealloc {
    [_tableView release];
    [_headerView release];
    [_freeLabel release];
    [_progressView release];
    [_estimateLabel release];
    [_items release];
    [_sections release];
    [_sectionGroups release];
    [_applyItem release];
    [_hudBaseText release];
    [super dealloc];
}

#pragma mark - Data loading

- (void)refreshTapped {
    if (_busy)
        return;
    _fresh = YES; /* full size recount on manual refresh */
    [self reloadData];
}

- (void)reloadData {
    if (_busy)
        return;
    _busy = YES;
    _tableView.userInteractionEnabled = NO;
    [self updateApplyButton];
    [self showOverlay:L(@"HUD_LOADING") mode:1];
    [self performSelectorInBackground:@selector(loadInBackground) withObject:nil];
}

- (void)loadInBackground {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    BOOL fresh = _fresh;
    _fresh = NO;
    NSArray *args = fresh ? [NSArray arrayWithObjects:@"list", @"fresh", nil]
                          : [NSArray arrayWithObject:@"list"];
    NSString *out = SIRunHelper(args);
    [self performSelectorOnMainThread:@selector(loadDone:) withObject:out waitUntilDone:YES];
    [pool release];
}

- (void)loadDone:(NSString *)out {
    [self hideOverlay];
    _tableView.userInteractionEnabled = YES;
    _busy = NO;
    [_items removeAllObjects];
    if (out) {
        NSArray *lines = [out componentsSeparatedByString:@"\n"];
        for (NSString *raw in lines) {
            if ([raw length] == 0)
                continue;
            if ([raw hasPrefix:@"ROOT\t"]) {
                NSArray *p = [raw componentsSeparatedByString:@"\t"];
                if ([p count] >= 3) {
                    _rootFree = strtoull([[p objectAtIndex:1] UTF8String], NULL, 10);
                    _rootTotal = strtoull([[p objectAtIndex:2] UTF8String], NULL, 10);
                }
            } else if ([raw hasPrefix:@"ENTRY\t"]) {
                NSArray *p = [raw componentsSeparatedByString:@"\t"];
                if ([p count] >= 6) {
                    NSMutableDictionary *d = [NSMutableDictionary dictionary];
                    [d setObject:[p objectAtIndex:1] forKey:@"id"];
                    [d setObject:[p objectAtIndex:2] forKey:@"path"];
                    [d setObject:[p objectAtIndex:3] forKey:@"state"];
                    [d setObject:[NSNumber numberWithUnsignedLongLong:strtoull([[p objectAtIndex:4] UTF8String], NULL, 10)] forKey:@"bytes"];
                    [d setObject:[p objectAtIndex:5] forKey:@"group"];
                    if ([p count] >= 7)
                        [d setObject:[p objectAtIndex:6] forKey:@"target"];
                    [_items addObject:d];
                }
            }
        }
    }

    [_sections removeAllObjects];
    [_sectionGroups removeAllObjects];
    NSArray *groups = [NSArray arrayWithObjects:@"media", @"lang", @"system", nil];
    for (NSString *g in groups) {
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *d in _items) {
            if (![[d objectForKey:@"group"] isEqualToString:g])
                continue;
            NSString *st = [d objectForKey:@"state"];
            if ([st isEqualToString:@"real"] || [st isEqualToString:@"stashed"]) {
                /* hide tiny entries: e.g. /System/Library/Fonts on iOS 5/6 holds only 8 KB of plists */
                if ([[d objectForKey:@"bytes"] unsignedLongLongValue] < 262144ULL)
                    continue;
                [arr addObject:d];
            }
        }
        if ([arr count] > 0) {
            [_sections addObject:arr];
            [_sectionGroups addObject:g];
        }
    }

    [self updateHeader];
    [_tableView reloadData];
    [self updateApplyButton];

    if ((!out || [out length] == 0) && !_helperMissingShown) {
        _helperMissingShown = YES;
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:L(@"HELPER_ERR_TITLE")
                                                     message:L(@"HELPER_ERR_MSG")
                                                    delegate:nil
                                           cancelButtonTitle:L(@"BTN_OK")
                                           otherButtonTitles:nil];
        [av show];
        [av release];
    }
}

- (void)updateHeader {
    uint64_t used = _rootTotal > _rootFree ? _rootTotal - _rootFree : 0;
    _freeLabel.text = [NSString stringWithFormat:L(@"USED_OF"), SIFormatMB(used), SIFormatMB(_rootTotal)];
    /* the bar shows the USED share (label "Used X of Y MB") */
    _progressView.progress = _rootTotal > 0 ? (CGFloat)used / (CGFloat)_rootTotal : 0.0f;

    int pendingCount = 0;
    long long delta = 0;
    for (NSDictionary *d in _items) {
        NSNumber *p = [d objectForKey:@"pending"];
        if (!p)
            continue;
        pendingCount++;
        long long b = [[d objectForKey:@"bytes"] longLongValue];
        delta += [p boolValue] ? b : -b;
    }
    UIColor *hintColor = _ios7 ? [UIColor colorWithWhite:0.56f alpha:1.0f] : [UIColor grayColor];
    UIColor *goodColor = _ios7 ? [UIColor colorWithRed:0.18f green:0.62f blue:0.30f alpha:1.0f]
                               : [UIColor colorWithRed:0.0f green:0.45f blue:0.1f alpha:1.0f];
    UIColor *badColor = _ios7 ? [UIColor colorWithRed:1.0f green:0.23f blue:0.19f alpha:1.0f]
                              : [UIColor colorWithRed:0.7f green:0.1f blue:0.1f alpha:1.0f];
    if (pendingCount == 0) {
        _estimateLabel.textColor = hintColor;
        _estimateLabel.text = L(@"SELECT_HINT");
    } else if (delta > 0) {
        _estimateLabel.textColor = goodColor;
        _estimateLabel.text = [NSString stringWithFormat:L(@"FREES_UP"), SIFormatBytes((uint64_t)delta)];
    } else if (delta < 0) {
        _estimateLabel.textColor = badColor;
        _estimateLabel.text = [NSString stringWithFormat:L(@"WILL_TAKE"), SIFormatBytes((uint64_t)(-delta))];
    } else {
        _estimateLabel.textColor = hintColor;
        _estimateLabel.text = L(@"NO_CHANGE");
    }
}

- (void)updateApplyButton {
    int n = 0;
    for (NSDictionary *d in _items) {
        if ([d objectForKey:@"pending"])
            n++;
    }
    if (n > 0)
        _applyItem.title = [NSString stringWithFormat:L(@"APPLY_N"), n];
    else
        _applyItem.title = L(@"APPLY");
    _applyItem.enabled = (n > 0 && !_busy);
    self.navigationItem.leftBarButtonItem.enabled = !_busy;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)[_sections count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[[_sections objectAtIndex:section] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSString *t = SISectionTitle([_sectionGroups objectAtIndex:section]);
    return _ios7 ? [t uppercaseString] : t;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"SIItemCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid] autorelease];
        if (_ios7) {
            cell.textLabel.font = [UIFont systemFontOfSize:17];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
            cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.56f alpha:1.0f];
        } else {
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
            cell.detailTextLabel.textColor = [UIColor grayColor];
        }
        cell.detailTextLabel.numberOfLines = 2;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectZero];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        [sw release];
    }
    NSDictionary *item = [[_sections objectAtIndex:indexPath.section] objectAtIndex:indexPath.row];
    NSString *ident = [item objectForKey:@"id"];
    NSString *path = [item objectForKey:@"path"];
    NSString *state = [item objectForKey:@"state"];
    uint64_t bytes = [[item objectForKey:@"bytes"] unsignedLongLongValue];
    BOOL stashed = [state isEqualToString:@"stashed"];
    NSNumber *pending = [item objectForKey:@"pending"];
    BOOL desired = pending ? [pending boolValue] : stashed;

    cell.textLabel.text = SITitleForId(ident);
    NSString *status;
    if (pending)
        status = desired ? L(@"ST_TO_STASH") : L(@"ST_TO_RESTORE");
    else
        status = stashed ? L(@"ST_STASHED_SUFFIX") : @"";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ • %@%@", path, SIFormatBytes(bytes), status];

    UISwitch *sw = (UISwitch *)cell.accessoryView;
    sw.tag = indexPath.section * 1000 + indexPath.row;
    sw.on = desired;
    sw.enabled = !_busy;
    cell.textLabel.textColor = _busy ? [UIColor grayColor] : [UIColor blackColor];
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    if (_busy)
        return;
    NSInteger section = sw.tag / 1000;
    NSInteger row = sw.tag % 1000;
    if (section >= (NSInteger)[_sections count] || row >= (NSInteger)[[_sections objectAtIndex:section] count])
        return;
    NSMutableDictionary *item = [[_sections objectAtIndex:section] objectAtIndex:row];
    BOOL stashed = [[item objectForKey:@"state"] isEqualToString:@"stashed"];
    BOOL desired = sw.isOn;
    if (desired == stashed)
        [item removeObjectForKey:@"pending"];
    else
        [item setObject:[NSNumber numberWithBool:desired] forKey:@"pending"];
    [_tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:row inSection:section]]
                      withRowAnimation:UITableViewRowAnimationNone];
    [self updateHeader];
    [self updateApplyButton];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    /* rows are not tappable: only the UISwitch itself toggles (iOS Settings-like behaviour) */
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
}

#pragma mark - Apply

- (NSMutableArray *)collectOps {
    NSMutableArray *ops = [NSMutableArray array];
    for (NSDictionary *d in _items) {
        NSNumber *pending = [d objectForKey:@"pending"];
        if (!pending)
            continue;
        BOOL desired = [pending boolValue];
        [ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                         desired ? @"stash" : @"unstash", @"cmd",
                         [d objectForKey:@"id"], @"id",
                         SITitleForId([d objectForKey:@"id"]), @"title",
                         [d objectForKey:@"bytes"], @"bytes", nil]];
    }
    return ops;
}

- (void)applyTapped {
    if (_busy)
        return;
    NSMutableArray *ops = [self collectOps];
    if ([ops count] == 0)
        return;
    NSMutableString *msg = [NSMutableString stringWithString:L(@"ALERT_CONFIRM_BODY")];
    for (NSDictionary *op in ops) {
        BOOL stash = [[op objectForKey:@"cmd"] isEqualToString:@"stash"];
        [msg appendFormat:@"\n• %@ — %@ (%@)", [op objectForKey:@"title"],
         stash ? L(@"OP_STASH") : L(@"OP_UNSTASH"),
         SIFormatBytes([[op objectForKey:@"bytes"] unsignedLongLongValue])];
    }
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:L(@"ALERT_CONFIRM_TITLE")
                                                 message:msg
                                                delegate:self
                                       cancelButtonTitle:L(@"BTN_CANCEL")
                                       otherButtonTitles:L(@"BTN_APPLY"), nil];
    av.tag = 1;
    [av show];
    [av release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (alertView.tag == 1 && buttonIndex == 1) {
        NSMutableArray *ops = [self collectOps];
        if ([ops count] == 0)
            return;
        _busy = YES;
        [self updateApplyButton];
        _tableView.userInteractionEnabled = NO;
        uint64_t overall = 0;
        for (NSDictionary *op in ops)
            overall += [[op objectForKey:@"bytes"] unsignedLongLongValue];
        _applyOverall = overall ? overall : 1;
        _applyBase = 0;
        [self showOverlay:L(@"HUD_WORKING") mode:2];
        [self performSelectorInBackground:@selector(applyInBackground:) withObject:ops];
    }
}

- (void)applyInBackground:(NSArray *)ops {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSMutableArray *results = [[NSMutableArray alloc] init];
    uint64_t base = 0;
    for (NSDictionary *op in ops) {
        _applyBase = base;
        _applyOpBytes = [[op objectForKey:@"bytes"] unsignedLongLongValue];
        NSString *out = SIRunHelper([NSArray arrayWithObjects:[op objectForKey:@"cmd"], [op objectForKey:@"id"], nil]);
        base += [[op objectForKey:@"bytes"] unsignedLongLongValue];
        BOOL ok = NO;
        NSString *detail = L(@"RESULT_NO_RESPONSE");
        if (out) {
            NSArray *lines = [out componentsSeparatedByString:@"\n"];
            BOOL sawStatus = NO;
            for (NSString *line in lines) {
                if ([line hasPrefix:@"OK"]) {
                    ok = YES;
                    detail = L(@"RESULT_DETAIL_OK");
                    sawStatus = YES;
                    break;
                } else if ([line hasPrefix:@"ERR\t"]) {
                    detail = [line substringFromIndex:4];
                    sawStatus = YES;
                    break;
                }
            }
            if (!sawStatus)
                detail = [lines count] > 0 ? [lines objectAtIndex:0] : L(@"RESULT_NO_RESPONSE");
        }
        [results addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                            [op objectForKey:@"title"], @"title",
                            [NSNumber numberWithBool:ok], @"ok",
                            detail, @"detail", nil]];
    }
    [self performSelectorOnMainThread:@selector(applyDone:) withObject:results waitUntilDone:YES];
    [results release];
    [pool release];
}

- (void)applyDone:(NSArray *)results {
    [self hideOverlay];
    _tableView.userInteractionEnabled = YES;
    _busy = NO;

    int okCount = 0;
    NSMutableString *msg = [NSMutableString string];
    for (NSDictionary *r in results) {
        BOOL ok = [[r objectForKey:@"ok"] boolValue];
        if (ok)
            okCount++;
        if ([msg length] > 0)
            [msg appendString:@"\n"];
        if (ok)
            [msg appendFormat:L(@"RESULT_OK_LINE"), [r objectForKey:@"title"]];
        else
            [msg appendFormat:L(@"RESULT_ERR_LINE"), [r objectForKey:@"title"], [r objectForKey:@"detail"]];
    }
    NSString *title = (okCount == (int)[results count]) ? L(@"RESULT_DONE") : L(@"RESULT_ERRORS");
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title
                                                 message:msg
                                                delegate:nil
                                       cancelButtonTitle:L(@"BTN_OK")
                                       otherButtonTitles:nil];
    [av show];
    [av release];
    [self reloadData];
}

#pragma mark - Overlay

- (UIView *)overlayHostView {
    return self.navigationController.view ? self.navigationController.view : self.view;
}

- (void)showOverlay:(NSString *)text mode:(NSInteger)mode {
    [self hideOverlay];
    _hudMode = mode;
    /* Never let the screen lock/sleep while a list refresh or a transfer is running:
     * locking during a big copy froze the UI after unlock on iOS 9. */
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    [_hudBaseText release];
    _hudBaseText = [text copy];

    UIView *navView = [self overlayHostView];
    UIView *v = [[UIView alloc] initWithFrame:navView.bounds];
    v.tag = 7777;
    v.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.18f];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    /* HUD panel like Cydia's "Refreshing..." / Find My iPhone */
    CGFloat pw = 180.0f, ph = 124.0f;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake((v.bounds.size.width - pw) / 2.0f,
                                                             (v.bounds.size.height - ph) / 2.0f - 10.0f,
                                                             pw, ph)];
    panel.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.80f];
    panel.layer.cornerRadius = _ios7 ? 12.0f : 16.0f;
    panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;

    UIActivityIndicatorView *ai = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    ai.frame = CGRectMake((pw - 37.0f) / 2.0f, 12.0f, 37.0f, 37.0f);
    [ai startAnimating];

    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(8.0f, 54.0f, pw - 16.0f, 22.0f)];
    l.tag = 7778;
    l.backgroundColor = [UIColor clearColor];
    l.textColor = [UIColor whiteColor];
    l.font = _ios7 ? [UIFont systemFontOfSize:15] : [UIFont boldSystemFontOfSize:15];
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumFontSize = 10.0f;
    l.textAlignment = UITextAlignmentCenter;
    l.text = text;

    UIProgressView *pv = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    pv.frame = _ios7 ? CGRectMake(16.0f, 90.0f, pw - 32.0f, 4.0f) : CGRectMake(16.0f, 88.0f, pw - 32.0f, 9.0f);
    pv.progress = 0.0f;
    if (_ios7) {
        if ([pv respondsToSelector:@selector(setTrackTintColor:)]) {
            [pv setValue:[UIColor colorWithWhite:1.0f alpha:0.3f] forKey:@"trackTintColor"];
            [pv setValue:[UIColor colorWithWhite:1.0f alpha:0.95f] forKey:@"progressTintColor"];
        }
    }
    _hudProgress = pv;

    [panel addSubview:ai];
    [panel addSubview:l];
    [panel addSubview:pv];
    [ai release];
    [l release];
    [v addSubview:panel];
    [panel release];
    [navView addSubview:v];
    [v release];

    _hudTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(pollProgress:) userInfo:nil repeats:YES];
}

- (void)pollProgress:(NSTimer *)timer {
    if (_hudMode == 0 || !_hudProgress)
        return;
    NSString *s = [NSString stringWithContentsOfFile:@"/tmp/stashit.progress" encoding:NSUTF8StringEncoding error:NULL];
    if (!s)
        return;
    NSArray *p = [s componentsSeparatedByString:@" "];
    if ([p count] < 3)
        return;
    NSString *kind = [p objectAtIndex:0];
    unsigned long long done = strtoull([[p objectAtIndex:1] UTF8String], NULL, 10);
    unsigned long long total = strtoull([[p objectAtIndex:2] UTF8String], NULL, 10);
    if (total == 0)
        return;
    float frac;
    if (_hudMode == 1 && ([kind isEqualToString:@"LIST"] || [kind isEqualToString:@"COPY"])) {
        /* COPY during loading = auto-restore of a legacy stash (fonts on iOS 7+) */
        frac = (float)((double)done / (double)total);
    } else if (_hudMode == 2 && [kind isEqualToString:@"COPY"]) {
        if (_applyOverall == 0)
            return;
        /* progress file carries logical bytes of the current copy; convert to the
         * operation's displayed (on-disk) size before adding to the running total */
        double cur = (double)done / (double)total;
        uint64_t overall = _applyBase + (uint64_t)((double)_applyOpBytes * cur);
        if (overall > _applyOverall)
            overall = _applyOverall;
        frac = (float)((double)overall / (double)_applyOverall);
    } else {
        return;
    }
    if (frac < 0.0f)
        frac = 0.0f;
    if (frac > 1.0f)
        frac = 1.0f;
    [_hudProgress setProgress:frac animated:YES];
    UIView *ov = [[self overlayHostView] viewWithTag:7777];
    UILabel *l = (UILabel *)[ov viewWithTag:7778];
    if (l && _hudBaseText)
        l.text = [NSString stringWithFormat:@"%@ %d%%", _hudBaseText, (int)(frac * 100.0f + 0.5f)];
}

- (void)hideOverlay {
    [UIApplication sharedApplication].idleTimerDisabled = NO;
    if (_hudTimer) {
        [_hudTimer invalidate];
        _hudTimer = nil;
    }
    [_hudProgress release];
    _hudProgress = nil;
    _hudMode = 0;
    UIView *v = [[self overlayHostView] viewWithTag:7777];
    if (v)
        [v removeFromSuperview];
}

@end
