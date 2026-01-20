#!/usr/bin/env bash

# 测试自动化脚本
ENV_FILE="test_suite.env"
SCRIPT="safe_export.sh"

echo "=== 环境变量解析器自动化测试 ==="

# 检查脚本是否存在
if [ ! -f "$SCRIPT" ]; then
    echo "错误: 找不到 $SCRIPT"
    exit 1
fi

# 在子 shell 中执行
(
    source "$SCRIPT" "$ENV_FILE" > /dev/null
    
    assert_val() {
        local key="$1"
        local expected="$2"
        local actual="${!key}"
        if [ "$actual" == "$expected" ]; then
            echo -e "[\033[32mPASS\033[0m] $key"
        else
            echo -e "[\033[31mFAIL\033[0m] $key"
            echo "  预期: [$expected]"
            echo "  实际: [$actual]"
            return 1
        fi
    }

    echo "正在校验解析结果..."
    
    assert_val "SIMPLE" "hello_world"
    assert_val "SPECIAL_CHARS" '!@#$%^&*()_+{}[]:;"<>,.?/~`|'
    assert_val "EQUAL_IN_VAL" "key=value=more"
    assert_val "DOCKER_STYLE" "part1 part2 part3"
    assert_val "NAKED_MULTILINE" $'line1\nline2\nline3'
    assert_val "LOOKALIKE" $'This is not a key\nFAKE_KEY=fake_value\nStill part of the same variable'
    assert_val "VAR_123_ABC" "numeric_underscore"
)

if [ $? -eq 0 ]; then
    echo -e "\n\033[32m所有测试用例通过！\033[0m"
else
    echo -e "\n\033[31m部分测试用例失败。\033[0m"
    exit 1
fi
