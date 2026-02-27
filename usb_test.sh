#!/bin/bash

# ============================================
# U 盘真实容量与速度检测脚本 (增强版)
# 适用于 macOS
# ============================================

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m'

# 报告文件
REPORT_FILE="usb_test_report_$(date +%Y%m%d_%H%M%S).txt"

# 日志函数
log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_step() { echo -e "${CYAN}[STEP]${NC} $1"; }

# 写入报告
write_report() { echo "$1" | tee -a "$REPORT_FILE"; }

# 清理函数
cleanup() {
    if [[ -n "$TEST_DIR" ]] && [[ -d "$TEST_DIR" ]]; then
        rm -rf "$TEST_DIR"
    fi
}
trap cleanup EXIT

# ============================================
# 初始化
# ============================================
echo ""
echo "╔════════════════════════════════════════╗"
echo "║   U 盘真实容量与速度检测工具 (增强版)   ║"
echo "╚════════════════════════════════════════╝"
echo ""

# 初始化报告文件
cat > "$REPORT_FILE" << EOF
============================================
U 盘真实容量与速度检测报告
生成时间：$(date "+%Y-%m-%d %H:%M:%S")
主机名：$(hostname)
系统：$(uname -a)
============================================

EOF

# ============================================
# 步骤 1: 选择 U 盘
# ============================================
log_step "步骤 1/5: 选择存储设备"
echo ""
echo "已连接的存储设备："
echo "─────────────────────────────────────────"

# 获取设备列表并标注类型
diskutil list 2>/dev/null | while IFS= read -r line; do
    if [[ "$line" =~ ^/dev/disk ]]; then
        DISK_ID=$(echo "$line" | grep -oE 'disk[0-9]+')
        
        # 判断设备类型
        if echo "$line" | grep -qi "internal"; then
            TYPE="💻 内置硬盘"
        elif echo "$line" | grep -qi "external"; then
            TYPE="🔌 USB 设备"
        elif echo "$line" | grep -qi "synthesized"; then
            TYPE="📁 虚拟磁盘"
        else
            TYPE="❓ 未知类型"
        fi
        
        # 获取容量
        SIZE=$(diskutil info "/dev/$DISK_ID" 2>/dev/null | grep "Disk Size" | head -1 | awk -F: '{print $2}' | xargs)
        
        echo -e "  ${DISK_ID}  ${TYPE}  ${SIZE}"
    fi
done

echo "─────────────────────────────────────────"
echo ""
echo -n "请输入设备号 (例如 disk4 或 disk4s2): "
read DISK_NUM

if [[ -z "$DISK_NUM" ]]; then
    log_error "未输入设备号，退出"
    exit 1
fi

DISK="/dev/$DISK_NUM"

# 验证设备是否存在
if ! diskutil info "$DISK" &>/dev/null; then
    log_error "设备 $DISK 不存在或无法访问"
    exit 1
fi

# 获取设备类型
DEVICE_INFO=$(diskutil info "$DISK" 2>/dev/null)
if echo "$DEVICE_INFO" | grep -qi "internal"; then
    DEVICE_TYPE="内置硬盘"
elif echo "$DEVICE_INFO" | grep -qi "external"; then
    DEVICE_TYPE="USB 设备"
else
    DEVICE_TYPE="其他"
fi

log_success "已选择：$DISK ($DEVICE_TYPE)"

# 获取挂载点
MOUNT_POINT=$(diskutil info "$DISK" 2>/dev/null | grep "Mount Point" | awk -F: '{print $2}' | xargs)

if [[ -z "$MOUNT_POINT" ]]; then
    log_info "设备未挂载，尝试挂载..."
    
    # 如果是整盘，尝试查找数据分区
    if [[ "$DISK_NUM" =~ ^disk[0-9]+$ ]]; then
        DATA_PART=$(diskutil list "$DISK" 2>/dev/null | grep -E "Microsoft Basic Data|exFAT|FAT32|Apple_HFS|APFS" | head -1 | awk '{print $NF}')
        if [[ -n "$DATA_PART" ]]; then
            DISK="/dev/$DATA_PART"
            DISK_NUM="$DATA_PART"
            log_info "使用分区：$DISK"
        fi
    fi
    
    diskutil mount "$DISK" 2>/dev/null || true
    MOUNT_POINT=$(diskutil info "$DISK" 2>/dev/null | grep "Mount Point" | awk -F: '{print $2}' | xargs)
fi

if [[ -z "$MOUNT_POINT" ]]; then
    log_error "无法挂载设备，请检查是否已格式化"
    echo ""
    echo "格式化命令示例:"
    echo "  diskutil eraseDisk exFAT USB256G /dev/disk4"
    exit 1
fi

log_info "挂载点：$MOUNT_POINT"

# 写入基本信息到报告
write_report "============================================"
write_report "一、设备基本信息"
write_report "============================================"
write_report "设备标识：$DISK"
write_report "设备类型：$DEVICE_TYPE"
write_report "挂载点：$MOUNT_POINT"
write_report ""
diskutil info "$DISK" | grep -E "Device Identifier|Disk Size|Protocol|File System|Volume Name|Volume Total Space|Volume Free Space" | while read line; do
    write_report "  $line"
done

# ============================================
# 步骤 2: 选择测试模式
# ============================================
echo ""
log_step "步骤 2/5: 选择测试模式"
echo ""
echo "请选择容量测试范围:"
echo "  1) 快速测试 (10GB) - 约 5 分钟"
echo "  2) 完整测试 (全部可用空间) - 可能数小时"
echo "  3) 自定义容量"
echo "  4) 跳过容量测试 (仅速度测试)"
echo ""
echo -n "请选择 [1-4]: "
read CAPACITY_CHOICE

case $CAPACITY_CHOICE in
    1)
        MAX_CAPACITY_GB=10
        log_info "快速测试模式：10GB"
        ;;
    2)
        MAX_CAPACITY_GB=0  # 0 表示无限制
        log_info "完整测试模式：全部容量"
        ;;
    3)
        echo -n "请输入测试容量 (GB): "
        read CUSTOM_GB
        MAX_CAPACITY_GB=${CUSTOM_GB:-10}
        log_info "自定义测试容量：${MAX_CAPACITY_GB}GB"
        ;;
    4)
        MAX_CAPACITY_GB=-1  # -1 表示跳过
        log_info "跳过容量测试"
        ;;
    *)
        MAX_CAPACITY_GB=10
        log_warn "无效选择，使用默认值 10GB"
        ;;
esac

# ============================================
# 步骤 3: 连续读写速度测试
# ============================================
echo ""
log_step "步骤 3/5: 连续读写速度测试"
write_report ""
write_report "============================================"
write_report "二、连续读写速度测试"
write_report "============================================"

TEST_DIR="$MOUNT_POINT/.usb_test_$$"
mkdir -p "$TEST_DIR"
TEST_FILE="$TEST_DIR/speed_test.dat"
TEST_SIZE_MB=1024  # 1GB

# 连续写入
echo -n "  连续写入测试 (1GB)... "
START_TIME=$(date +%s.%N)
if dd if=/dev/zero of="$TEST_FILE" bs=1m count=$TEST_SIZE_MB conv=fsync 2>/dev/null; then
    END_TIME=$(date +%s.%N)
    DURATION=$(echo "$END_TIME - $START_TIME" | bc)
    WRITE_SPEED=$(echo "scale=2; $TEST_SIZE_MB / $DURATION" | bc)
    echo -e "${GREEN}完成${NC}"
    write_report ""
    write_report "1. 连续写入测试:"
    write_report "   文件大小：${TEST_SIZE_MB} MB"
    write_report "   写入时间：${DURATION} 秒"
    write_report "   写入速度：${WRITE_SPEED} MB/s"
    log_success "连续写入：${WRITE_SPEED} MB/s"
    CONT_WRITE_SPEED=$WRITE_SPEED
else
    echo -e "${RED}失败${NC}"
    write_report "   写入失败!"
    log_error "连续写入测试失败"
    CONT_WRITE_SPEED="N/A"
fi

# 清除缓存
sync
purge 2>/dev/null || true
sleep 1

# 连续读取
echo -n "  连续读取测试 (1GB)... "
START_TIME=$(date +%s.%N)
if dd if="$TEST_FILE" of=/dev/null bs=1m 2>/dev/null; then
    END_TIME=$(date +%s.%N)
    DURATION=$(echo "$END_TIME - $START_TIME" | bc)
    READ_SPEED=$(echo "scale=2; $TEST_SIZE_MB / $DURATION" | bc)
    echo -e "${GREEN}完成${NC}"
    write_report ""
    write_report "2. 连续读取测试:"
    write_report "   文件大小：${TEST_SIZE_MB} MB"
    write_report "   读取时间：${DURATION} 秒"
    write_report "   读取速度：${READ_SPEED} MB/s"
    log_success "连续读取：${READ_SPEED} MB/s"
    CONT_READ_SPEED=$READ_SPEED
else
    echo -e "${RED}失败${NC}"
    write_report "   读取失败!"
    log_error "连续读取测试失败"
    CONT_READ_SPEED="N/A"
fi

# ============================================
# 步骤 4: 4K 随机读写测试
# ============================================
echo ""
log_step "步骤 4/5: 4K 随机读写测试"
write_report ""
write_report "============================================"
write_report "三、4K 随机读写测试"
write_report "============================================"

TEST_FILE_4K="$TEST_DIR/random_test.dat"

# 创建测试文件
echo -n "  准备测试文件 (256MB)... "
dd if=/dev/zero of="$TEST_FILE_4K" bs=1m count=256 conv=fsync 2>/dev/null
echo -e "${GREEN}完成${NC}"

BLOCK_SIZE=4096
BLOCK_COUNT=5000

# 4K 随机写入
echo -n "  4K 随机写入测试... "
START_TIME=$(date +%s.%N)
for i in $(seq 1 $BLOCK_COUNT); do
    OFFSET=$((RANDOM % 65536))
    dd if=/dev/zero of="$TEST_FILE_4K" bs=$BLOCK_SIZE count=1 seek=$OFFSET conv=notrunc 2>/dev/null
done
END_TIME=$(date +%s.%N)

DURATION=$(echo "$END_TIME - $START_TIME" | bc)
IOPS_WRITE=$(echo "scale=0; $BLOCK_COUNT / $DURATION" | bc)
THROUGHPUT_WRITE=$(echo "scale=2; $BLOCK_COUNT * $BLOCK_SIZE / $DURATION / 1024 / 1024" | bc)

echo -e "${GREEN}完成${NC}"
write_report ""
write_report "1. 4K 随机写入:"
write_report "   测试次数：$BLOCK_COUNT 次"
write_report "   块大小：4 KB"
write_report "   测试时间：${DURATION} 秒"
write_report "   4K 写入 IOPS: $IOPS_WRITE"
write_report "   4K 写入吞吐量：${THROUGHPUT_WRITE} MB/s"
log_success "4K 写入：$IOPS_WRITE IOPS"

# 清除缓存
sync
purge 2>/dev/null || true
sleep 1

# 4K 随机读取
echo -n "  4K 随机读取测试... "
START_TIME=$(date +%s.%N)
for i in $(seq 1 $BLOCK_COUNT); do
    OFFSET=$((RANDOM % 65536))
    dd if="$TEST_FILE_4K" of=/dev/null bs=$BLOCK_SIZE count=1 skip=$OFFSET 2>/dev/null
done
END_TIME=$(date +%s.%N)

DURATION=$(echo "$END_TIME - $START_TIME" | bc)
IOPS_READ=$(echo "scale=0; $BLOCK_COUNT / $DURATION" | bc)
THROUGHPUT_READ=$(echo "scale=2; $BLOCK_COUNT * $BLOCK_SIZE / $DURATION / 1024 / 1024" | bc)

echo -e "${GREEN}完成${NC}"
write_report ""
write_report "2. 4K 随机读取:"
write_report "   测试次数：$BLOCK_COUNT 次"
write_report "   块大小：4 KB"
write_report "   测试时间：${DURATION} 秒"
write_report "   4K 读取 IOPS: $IOPS_READ"
write_report "   4K 读取吞吐量：${THROUGHPUT_READ} MB/s"
log_success "4K 读取：$IOPS_READ IOPS"

# ============================================
# 步骤 5: 容量真实性测试
# ============================================
if [[ $MAX_CAPACITY_GB -ge 0 ]]; then
    echo ""
    log_step "步骤 5/5: 容量真实性测试"
    write_report ""
    write_report "============================================"
    write_report "四、容量真实性测试"
    write_report "============================================"
    
    # 获取标称容量
    REPORTED_SIZE=$(diskutil info "$DISK" | grep "Disk Size" | awk -F: '{print $2}' | xargs)
    AVAILABLE_BYTES=$(df -P "$MOUNT_POINT" | tail -1 | awk '{print $4 * 1024}')
    
    write_report "标称容量：$REPORTED_SIZE"
    write_report "文件系统可用空间：$(echo "scale=2; $AVAILABLE_BYTES / 1024 / 1024 / 1024" | bc) GB"
    
    SEGMENT_SIZE=$((512 * 1024 * 1024))
    TOTAL_WRITTEN=0
    SEGMENT_COUNT=0
    FAILED=false
    
    # 计算最大段数
    if [[ $MAX_CAPACITY_GB -eq 0 ]]; then
        MAX_SEGMENTS=999  # 无限制
    else
        MAX_SEGMENTS=$((MAX_CAPACITY_GB * 2))  # 每段 512MB
    fi
    
    echo ""
    log_info "开始分段写入测试 (每段 512MB)..."
    echo "  最大测试容量：$([[ $MAX_CAPACITY_GB -eq 0 ]] && echo "无限制" || echo "${MAX_CAPACITY_GB}GB")"
    echo ""
    
    for i in $(seq 1 $MAX_SEGMENTS); do
        SEGMENT_FILE="$TEST_DIR/cap_seg_$i.dat"
        
        # 写入数据
        if dd if=/dev/zero of="$SEGMENT_FILE" bs=1m count=512 conv=fsync 2>/dev/null; then
            TOTAL_WRITTEN=$((TOTAL_WRITTEN + SEGMENT_SIZE))
            CURRENT_GB=$(echo "scale=2; $TOTAL_WRITTEN / 1024 / 1024 / 1024" | bc)
            echo -ne "\r  ${GREEN}已写入${NC} $i 段 (${CURRENT_GB} GB)"
            
            # 检查磁盘空间
            FREE_BYTES=$(df -P "$MOUNT_POINT" | tail -1 | awk '{print $4 * 1024}')
            if [[ $FREE_BYTES -lt $((SEGMENT_SIZE + 100000000)) ]]; then
                echo ""
                log_info "磁盘空间不足，停止测试"
                break
            fi
        else
            echo ""
            log_warn "第 $i 段写入失败"
            write_report "  第 $i 段 (512MB): 写入失败"
            FAILED=true
            break
        fi
    done
    
    echo ""
    
    ACTUAL_CAPACITY_GB=$(echo "scale=2; $TOTAL_WRITTEN / 1024 / 1024 / 1024" | bc)
    write_report ""
    write_report "实测可用容量：${ACTUAL_CAPACITY_GB} GB"
    write_report "测试段数：$SEGMENT_COUNT 段"
    
    if [[ "$FAILED" == "false" ]]; then
        write_report "状态：✓ 正常"
        log_success "容量测试完成，未发现异常"
    else
        write_report "状态：⚠️ 异常 (可能是扩容盘或坏块)"
        log_error "检测到容量异常!"
    fi
else
    log_info "跳过容量测试"
    ACTUAL_CAPACITY_GB="N/A"
fi

# ============================================
# 生成总结报告
# ============================================
write_report ""
write_report "============================================"
write_report "五、测试总结"
write_report "============================================"
write_report ""
write_report "设备：$DISK ($DEVICE_TYPE)"
write_report "测试时间：$(date "+%Y-%m-%d %H:%M:%S")"
write_report ""
write_report "【速度性能】"
write_report "  连续写入：${CONT_WRITE_SPEED} MB/s"
write_report "  连续读取：${CONT_READ_SPEED} MB/s"
write_report "  4K 写入 IOPS: $IOPS_WRITE"
write_report "  4K 读取 IOPS: $IOPS_READ"
write_report ""

if [[ "$ACTUAL_CAPACITY_GB" != "N/A" ]]; then
    write_report "【容量检测】"
    write_report "  标称容量：$REPORTED_SIZE"
    write_report "  实测容量：${ACTUAL_CAPACITY_GB} GB"
    if [[ "$FAILED" == "false" ]]; then
        write_report "  状态：✓ 正常"
    else
        write_report "  状态：⚠️ 异常"
    fi
    write_report ""
fi

# 性能评级
write_report "【性能评级】"
if [[ "$CONT_READ_SPEED" != "N/A" ]]; then
    if (( $(echo "$CONT_READ_SPEED > 100" | bc -l) )); then
        write_report "  整体评级：⭐⭐⭐⭐⭐ 优秀 (USB 3.1/3.2 水平)"
    elif (( $(echo "$CONT_READ_SPEED > 50" | bc -l) )); then
        write_report "  整体评级：⭐⭐⭐⭐ 良好 (USB 3.0 水平)"
    elif (( $(echo "$CONT_READ_SPEED > 20" | bc -l) )); then
        write_report "  整体评级：⭐⭐⭐ 一般 (USB 2.0 高速)"
    else
        write_report "  整体评级：⭐⭐ 较慢 (USB 2.0 或以下)"
    fi
fi

write_report ""
write_report "============================================"
write_report "报告已保存：$(pwd)/$REPORT_FILE"
write_report "============================================"

echo ""
echo "╔════════════════════════════════════════╗"
echo "║           测试完成!                    ║"
echo "╚════════════════════════════════════════╝"
log_success "报告已保存至：$REPORT_FILE"
echo ""
cat "$REPORT_FILE"
