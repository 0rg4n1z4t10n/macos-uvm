# The UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 1800 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest.log
g "/usr/local/uvm/census.sh" > log/census506.txt; diff <(awk '{print $NF}' log/census505.txt | sort) <(awk '{print $NF}' log/census506.txt | sort)
