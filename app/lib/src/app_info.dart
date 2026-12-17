/// 应用版本号，由 `scripts/bump_version.py` 同步维护。
///
/// 构建号 = 主 * 10000 + 次 * 100 + 修订，保证语义版本递增时
/// Android versionCode 一定递增，可以覆盖升级。
library;

const String appVersion = '1.0.0';
const int appBuild = 10000;
