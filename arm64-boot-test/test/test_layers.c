#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/stat.h>
#include "uvm.h"
static const char *with(const char *json) {
    static char d[] = "/tmp/uvm-test-layers/layer"; mkdir(d, 0755);
    FILE *f = fopen("/tmp/uvm-test-layers/layer/uvm-layer.json", "w"); fputs(json, f); fclose(f); return d;
}
int main(void) {
    system("rm -rf /tmp/uvm-test-layers; mkdir -p /tmp/uvm-test-layers/target; ln -s target /tmp/uvm-test-layers/link; touch /tmp/uvm-test-layers/file");
    assert(!strcmp(layer_place(with("{\"mount\": \"/tmp/uvm-test-layers/target\", \"libraries\": true}")), "/tmp/uvm-test-layers/target"));
    assert(!layer_place(with("{\"mount\": \"/tmp/uvm-test-layers/link\"}")) && !layer_place(with("{\"mount\": \"/tmp/uvm-test-layers/file\"}")) && !layer_place(with("{\"mount\": \"/tmp/uvm-test-layers/no\"}")));
    assert(!layer_place(with("{\"mount\": \"/tmp/../tmp\"}")) && !layer_place(with("{\"mount\": \"tmp\"}")) && !layer_place(with("{}")) && !layer_place(with("x")));
    assert(!layer_place("/tmp/uvm-test-layers/none"));
    assert(!layer_found(with("{\"order\": 5, \"path\": [\"bin\"]}")) && !layers_bring_libraries());
    assert(!layer_found("/tmp/uvm-test-layers/none") && layer_found(with("x")) == 1 && !layers_bring_libraries());
    assert(!layer_found(with("{\"libraries\": false}")) && !layers_bring_libraries());
    assert(!layer_found(with("{\"libraries\": true}")) && layers_bring_libraries());
    assert(!strcmp(layers_path("rest"), "/tmp/uvm-test-layers/layer/bin:rest"));
    puts("layers: ok");
}
uint64_t now_ns(void) { return 0; }
