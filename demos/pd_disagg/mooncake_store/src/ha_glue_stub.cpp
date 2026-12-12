// ha_glue_stub.cpp — HA 面符号占位（支线胶水，非上游代码）
//
// master.cpp 的 HA 分支编译期引用 MasterServiceSupervisor（定义在
// ha_helper.cpp → etcd_helper.h → Go CGO wrapper libetcd_wrapper，需要
// Go 工具链）。单卡非 HA 运行绝不触达该分支；本 stub 提供符号定义使链接
// 通过——HA 模式（--enable_ha）不可用，如实记录。
#include "ha_helper.h"
#include "http_metadata_server.h"

namespace mooncake {

MasterServiceSupervisor::MasterServiceSupervisor(
    const MasterServiceSupervisorConfig &config) {}
MasterServiceSupervisor::~MasterServiceSupervisor() = default;
int MasterServiceSupervisor::Start() {
    LOG(ERROR) << "HA supervisor is stubbed out in this extraction "
                  "(single-card non-HA only)";
    return -1;
}

// HttpMetadataServer 有真实实现（http_metadata_server.cpp）——仅 Supervisor
// （HA 控制面）需要占位；非 HA 运行不会触达本符号。

}  // namespace mooncake
