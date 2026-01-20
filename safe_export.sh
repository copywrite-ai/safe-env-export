#!/usr/bin/env bash
set -euo pipefail  # 严格模式：报错退出、未定义变量报错、管道失败整体报错

# 脚本元信息
SCRIPT_NAME="safe-export-env.sh"
VERSION="2.0"

# 彩色日志函数
print_info() { echo -e "\033[34m[INFO] $1\033[0m"; }
print_success() { echo -e "\033[32m[SUCCESS] $1\033[0m"; }
print_error() { echo -e "\033[31m[ERROR] $1\033[0m" >&2; }
print_warn() { echo -e "\033[33m[WARN] $1\033[0m"; }

# 用法说明
usage() {
    cat << EOF
$SCRIPT_NAME v$VERSION - 安全解析env文件并导出环境变量（支持原生多行值）

用法: source $SCRIPT_NAME <env文件路径> [可选: 变量名前缀]

核心特性:
  1. ✅ 自动识别原生多行值（无需手动加\续行符）
  2. ✅ 兼容Docker风格\续行符格式
  3. ✅ 自动转义所有特殊字符（空格、=、\$、"、'等）
  4. ✅ 严格校验+精准错误提示（行号、格式问题）
  5. ✅ 可选前缀过滤、跨平台换行符兼容

示例:
  source $SCRIPT_NAME ./secret.env          # 导出所有变量
  source $SCRIPT_NAME ./secret.env APP_     # 仅导出以APP_开头的变量
  source $SCRIPT_NAME ./secret.env --help   # 查看帮助
EOF
}

# 核心解析函数
parse_and_export_env() {
    local env_file="$1"
    local prefix_filter="${2:-}"
    local line_cnt=0
    local current_key=""
    local current_val=""
    local in_continuation=false
    local quote_type="" # " or ' or empty

    if [ ! -f "$env_file" ] || [ ! -r "$env_file" ]; then
        print_error "文件不可读: $env_file"
        return 1
    fi

    print_info "解析 $env_file ..."

    while IFS= read -r line || [ -n "$line" ]; do
        line_cnt=$((line_cnt + 1))
        line="${line//$'\r'/}" # 移除 Windows 换行符

        # 1. 续行符模式
        if [ "$in_continuation" = true ]; then
            if [[ "$line" =~ \\$ ]]; then
                current_val+="${line%\\}"
            else
                current_val+="$line"
                in_continuation=false
                # 检查是否结束引号状态
                if [ -n "$quote_type" ]; then
                    if [[ "$current_val" == *"$quote_type" ]]; then quote_type=""; fi
                fi
            fi
            continue
        fi

        # 2. 引号内模式
        if [ -n "$quote_type" ]; then
            current_val+=$'\n'"$line"
            if [[ "$line" == *"$quote_type" ]]; then
                quote_type=""
            fi
            continue
        fi

        # 3. 新变量起始
        if [[ "$line" =~ ^[[:space:]]*([a-zA-Z_][a-zA-Z0-9_]*)=(.*)$ ]]; then
            local matched_key="${BASH_REMATCH[1]}"
            local matched_val="${BASH_REMATCH[2]}"

            if [ -n "$current_key" ]; then
                _export_variable "$current_key" "$current_val" "$prefix_filter"
            fi

            current_key="$matched_key"
            current_val="$matched_val"

            # 引号识别
            if [[ "$current_val" =~ ^\" ]]; then
                quote_type="\""
                if [[ "${current_val:1}" == *\"* ]]; then quote_type=""; fi
            elif [[ "$current_val" =~ ^\' ]]; then
                quote_type="\'"
                if [[ "${current_val:1}" == *\'* ]]; then quote_type=""; fi
            fi

            # 续行检测 (必须是物理行末尾的 \)
            if [[ "$current_val" =~ \\$ ]]; then
                current_val="${current_val%\\}"
                in_continuation=true
            fi
            continue
        fi

        # 4. 如果当前有活跃变量（处理裸多行）
        if [ -n "$current_key" ]; then
            # 裸多行中，碰到注释行视为变量结束
            if [[ "$line" =~ ^[[:space:]]*# ]]; then
                _export_variable "$current_key" "$current_val" "$prefix_filter"
                current_key=""
                current_val=""
                continue
            fi
            current_val+=$'\n'"$line"
            continue
        fi

        # 5. 跳过注释或空行
        local trimmed
        trimmed=$(echo "$line" | sed 's/^[[:space:]]*//')
        if [ -z "$trimmed" ] || [[ "$trimmed" == \#* ]]; then
            continue
        fi

        print_warn "第 $line_cnt 行被跳过: $line"
    done < "$env_file"

    if [ -n "$current_key" ]; then
        _export_variable "$current_key" "$current_val" "$prefix_filter"
    fi

    print_success "解析完成"
}

# 内部函数：安全导出单个变量
_export_variable() {
    local key="$1"
    local val="$2"
    local filter="$3"

    # 1. 前缀过滤
    if [ -n "$filter" ] && [[ "$key" != "$filter"* ]]; then
        return 0
    fi

    # 2. 修剪末尾多余的换行符 (由多行解析逻辑产生)
    # 使用 bash 的参数扩展移除末尾换行
    val="${val%"${val##*[!$'\n']}"}"

    # 3. 处理首尾引号：移除成对的首尾引号
    if [[ ( ${val:0:1} == '"' && ${val: -1} == '"' ) || ( ${val:0:1} == "'" && ${val: -1} == "'" ) ]]; then
        # 兼容旧版本 bash (如 macOS 默认的 3.2) 的写法
        val="${val:1}"           # 移除第一个字符
        val="${val%?}"           # 移除最后一个字符
    fi

    # 4. 安全导出
    local escaped_key
    escaped_key=$(printf "%q" "$key")
    local escaped_val
    escaped_val=$(printf "%q" "$val")
    
    if eval "export $escaped_key=$escaped_val"; then
        # print_info "已导出: $key"
        return 0
    fi
    return 1
}

# 主逻辑
main() {
    # 帮助参数
    if [ $# -eq 0 ] || [[ "$1" == "-h" || "$1" == "--help" || "$1" == "-v" || "$1" == "--version" ]]; then
        usage
        return $([ $# -eq 0 ] || [[ "$1" == "-h" || "$1" == "--help" ]] && echo 1 || echo 0)
    fi

    # 参数数量校验
    if [ $# -gt 2 ]; then
        print_error "参数过多！最多2个参数，当前: $# 个"
        usage
        return 1
    fi

    local env_file="$1"
    local prefix_filter="${2:-}"

    # 执行解析
    parse_and_export_env "$env_file" "$prefix_filter"
}

# 执行主逻辑（仅source/直接运行时执行）
main "$@"