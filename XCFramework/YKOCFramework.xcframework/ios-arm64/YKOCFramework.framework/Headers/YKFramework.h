//
//  YKFramework.h
//  YKFramework
//
//  Created by edward on 2021/12/12.
//
// version 1.4.0


#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// dig 加密埋点通道的只读状态快照（`digStatus`）。任意线程可读，不进入内部串行队列。
typedef NS_ENUM(NSInteger, YKDigStatus) {
    /// 本进程从未以非空凭据调用 setAppKey；addDig 丢弃并计数。
    YKDigStatusNotConfigured = 0,
    /// 可以接收并落盘。
    YKDigStatusReady = 1,
    /// 最近一次 setAppKey 的 app_secret 不是有效 RSA-2048 SPKI，或等于 public_key，
    /// 或设备公钥暂时不可读（无法完成“等于 public_key”的硬性校验）；
    /// 新 addDig 丢弃并计数；已暂存事件保留，等待下一次有效 setAppKey。
    YKDigStatusInvalidKey = 2,
    /// 有效密钥已就绪，但最近一次刷盘/封存/恢复失败，或 epoch 切换被延迟；按退避重试，addDig 仍接收（受内存上限约束）。
    YKDigStatusWriteFailed = 3,
    /// setAppKey 已收到非空凭据，但激活尚未完成（配置写入/恢复/切换中）。
    /// addDig 接收并只存内存，不写盘、不安排计时器；seal 返回 NO。
    YKDigStatusPreparing = 4,
};

/// YKOCFramework 对外唯一入口：本地加密配置读取、设备标识、本地日志与加密 dig 埋点。
///
/// 全部方法为类方法，单例语义；没有实例。框架不做任何网络请求，也不暴露加解密、密钥、
/// 凭据或文件路径相关的 API。除明确说明“同步”的读取外，所有涉及磁盘的操作都在内部
/// 串行队列异步执行，调用方线程不做文件 IO、加密或 JSON 序列化。
///
/// 线程约定：所有方法任意线程可调用；`completion` 回调固定在主队列，且只回调一次。
@interface YKFramework : NSObject

+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;

#pragma mark - 初始化与配置

/// 写入 `app_config.json`（明文：app_key、app_secret、public_key、key_id、updated_at）。
/// 两个参数都是非空字符串才会写入，否则什么都不做。
///
/// 同步部分：参数非空时立即把 dig 置为 `Preparing`，因此同一线程随后调用的 `addDig`
/// 会进入内存缓冲而不是被丢弃。异步部分：在内部配置队列上生成/读取设备 RSA-2048 密钥、
/// 原子写入配置文件、校验 app_secret 并激活 dig。四个字段与现有文件完全相同时不重写
/// （`updated_at` 保持不变）。
///
/// `app_secret` 是宿主（服务端）RSA-2048 公钥的 Base64 SPKI（294 字节 DER），用于加密
/// dig 批次；私钥只能在服务端。等于设备 `public_key` 的值会被 dig 拒绝（`InvalidKey`），
/// 但配置文件仍会写入。
+ (void)setAppKey:(NSString *)appKey appSecret:(NSString *)appSecret;

/// 同上，并在配置写入结束后于主队列回调一次。
/// `success` 只表示 `app_config.json` 是否写入成功，不表示 dig 是否可用：配置写入失败但
/// `app_secret` 有效时，仍返回 `NO` 且 `digStatus` 可为 `Ready`，宿主必须同时检查 `digStatus`。
/// 回调在激活（恢复/epoch 切换尝试）之后派发，此时 `digStatus` 已反映激活结果；
/// `Preparing` 期间缓冲的事件在回调之后立即刷盘，不等待回调返回。
+ (void)setAppKey:(NSString *)appKey
        appSecret:(NSString *)appSecret
       completion:(nullable void (^)(BOOL success))completion;

/// 读取 `online_config.yk`，用设备私钥解密、校验 JSON 后整体替换不可变配置快照，并在
/// 主队列回调一次。文件缺失、解密失败或 JSON 非法时回调 `NO`，并保留上一次成功的快照。
/// 重复调用以最后一次成功的结果为准。加载前会按当前设备密钥刷新 `app_config.json` 的
/// `public_key`/`key_id`（凭据不变）；要求已通过 `setAppKey` 生成设备密钥。
+ (void)prepareWithCompletion:(nullable void (^)(BOOL success))complete;

/// 最近一次加载成功的完整配置字典；尚未加载或上次加载失败且从未成功时为 `nil`。
/// 内存中已有快照、或本次 `prepare` 之后已尝试过加载时只读内存；否则调用方线程会同步
/// 尝试加载一次（可能做磁盘 IO），因此高频路径应先 `prepare` 再读。
+ (nullable NSDictionary *)allConfig;

/// `allConfig` 中 `key` 对应的值；未加载、键不存在或值为 JSON `null` 时为 `nil`。
+ (nullable id)configForKey:(NSString *)key;

#pragma mark - 设备与日志

/// 稳定的设备标识：首次调用时生成并保存到 Keychain，之后一直返回同一值。
/// 可能触发 Keychain 访问；结果同时作为加密记录中的 `device_id` 字段，不会出现在日志里。
+ (NSString *)deviceID;

/// 追加一行本地日志。`isError` 为 `YES` 时在 Release 构建写入 `Caches/YKFramework/error`
/// （上限 256 KiB，超出后清空并写入一行 `log truncated`）；Debug 构建只输出到控制台。
/// 格式化与写入都在内部日志队列异步完成，调用方不阻塞。日志行只带时间戳，不带 `device_id`。
+ (void)log:(NSString *)message isError:(BOOL)isError;

/// 清空 Release 错误日志文件（异步，与 `log:isError:` 同一队列，保证顺序）。
+ (void)clearLog;

#pragma mark - 加密 dig 埋点

/// 异步记录一条埋点。任意线程可调用；调用方线程不做文件 IO、加密或 JSON 序列化。
/// nil 参数按空串处理；label+message 原始 UTF-8 超过 2 MiB 时整条丢弃并计数。
/// Preparing 期间事件只进入内存待写队列，激活后才刷盘。
///
/// 事件在内部与设备信息（`device_id`、系统版本、机型、屏幕、App 版本，见设计 §9.3）一起
/// 序列化为 12 字段 JSON，用随机 AES-256-GCM 密钥加密；密钥用宿主公钥 RSA-OAEP 包裹后
/// 写入明文 batch 头。事件正文只存在于内存和密文中。
///
/// 接收门槛：`NotConfigured` / `InvalidKey` 时丢弃并计数；其余状态接收（待写队列超过
/// 10,000 条或 8 MiB 原始字节时丢弃最新事件并计数）。刷盘阈值：20 条、1 MiB 原始字节
/// 或首条事件后 2 秒；`WriteFailed` 期间只由退避计时器（2–60 秒）重试。
+ (void)addDigWithLabel:(nullable NSString *)label
                message:(nullable NSString *)message;

/// 当前 dig_current.jsonl 的字节数。同步 stat，不创建目录或文件；
/// 不存在、不可读或受保护不可访问时返回 0。0 不代表“埋点正常但没有事件”，
/// 需要区分时读取 digStatus。
+ (unsigned long long)currentDigFileSize;

/// 异步刷盘并封存当前文件，完成后在主队列回调一次。
/// success = YES 当且仅当：调用前已接收的所有事件要么已持久化（current 或封存文件），
/// 要么已被明确丢弃并计数；current 为空且无待写数据时不产生空文件。
/// NotConfigured / Preparing / InvalidKey 时直接回调 NO，数据保留。
///
/// 另外返回 NO 的情况：启动恢复尚未完成（文件内容还不能被信任，不做任何删除）、
/// current 存在但无法读取、重试缓冲或待写队列仍有未落盘数据、epoch 切换被延迟、
/// 重命名失败。封存文件名为 `dig_<encodedAppKey>_<sealedAtMs>.jsonl`，最多保留 20 个，
/// 超出后淘汰最旧的；文件只含 batch 头与密文，宿主上传后可自行删除。
+ (void)sealDigWithCompletion:(nullable void (^)(BOOL success))completion;

/// 线程安全的只读状态快照，见上面的枚举。
+ (YKDigStatus)digStatus;

/// 本进程启动以来因未配置、无效密钥、超限、队列溢出、无法序列化或加密失败而丢弃的事件总数。
/// 单调递增，线程安全；不包含被保留并等待重试的事件，也不包含封存后被保留策略淘汰的文件。
+ (NSUInteger)digDroppedEventCount;

@end

NS_ASSUME_NONNULL_END
