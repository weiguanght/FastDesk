"""Reuse the recorded Query probe against the pinned production function."""
import os
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def function(text, signature):
    start = text.index(signature)
    begin = text.index('{', start)
    depth = 0
    for i in range(begin, len(text)):
        depth += (text[i] == '{') - (text[i] == '}')
        if depth == 0:
            return text[start:i+1]
    raise ValueError(signature)

def main():
    if len(sys.argv) == 2:
        source = Path(sys.argv[1]).resolve()
    else:
        rev = tomllib.loads((ROOT/'libs/scrap/Cargo.toml').read_text())['dependencies']['hwcodec']['rev']
        cargo = Path(os.environ.get('CARGO_HOME', str(Path.home()/'.cargo')))
        candidates = list((cargo/'git/checkouts').glob('hwcodec-*/'+rev[:7]))
        source = next(p for p in candidates if subprocess.check_output(['git','-C',str(p),'rev-parse','HEAD'],text=True).strip() == rev)
    win = source/'cpp/common/platform/win'
    text = (win/'win.cpp').read_text()
    include = '#include "query_timing.h"' if (win/'query_timing.h').exists() else ''
    program = r'''
#include <chrono>
#include <cstdint>
#include <cstdio>
#define LOG_INFO(x) ((void)0)
#define LOG_TRACE(x) ((void)0)
INCLUDE
using BOOL = int; using HRESULT = int32_t;
const int TRUE=1, FALSE=0, S_OK=0, S_FALSE=1;
#define SUCCEEDED(hr) ((hr)>=0)
#define FAILED(hr) ((hr)<0)
int sleeps=0;
void Sleep(int) { ++sleeps; }
struct FakeQuery { void* Get() { return nullptr; } };
struct Context {
  bool fail; int calls=0, begins=0;
  HRESULT GetData(void*, BOOL* out, size_t, unsigned) {
    ++calls; *out=FALSE;
    if(fail) return -1;
    if(calls>=200) { *out=TRUE; return S_OK; }
    return S_FALSE;
  }
  void Begin(void*) { ++begins; }
};
struct NativeDevice { Context* context_; FakeQuery query_; bool Query(); void BeginQuery(); };
FUNCTIONS
int main() {
  Context normal{false}; NativeDevice a{&normal};
  if(!a.Query() || normal.calls!=200 || sleeps!=99) return 1;
  Context failed{true}; NativeDevice b{&failed}; sleeps=0;
  if(b.Query() || failed.calls!=1 || sleeps!=0) {
    printf("FAIL: failed GetData calls=%d sleeps=%d\n",failed.calls,sleeps); return 2;
  }
  a.BeginQuery();
  if(normal.begins!=0) return 3;
  puts("GPU Query: pending readiness, failure fast-exit, EVENT End-only: 3 passed");
}
'''.replace('INCLUDE',include).replace('FUNCTIONS',function(text,'bool NativeDevice::Query()')+'\n'+function(text,'void NativeDevice::BeginQuery()'))
    work=ROOT/'target/windows-video-optimization'; work.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as directory:
        directory=Path(directory); cpp=directory/'query.cpp'; cpp.write_text(program)
        binary=directory/('query.exe' if os.name=='nt' else 'query')
        if os.name=='nt':
            command=['cl','/nologo','/EHsc','/std:c++14','/O2',str(cpp),'/I'+str(win),'/Fe:'+str(binary)]
        else:
            command=[os.environ.get('CXX','clang++'),'-std=c++14','-O2',str(cpp),'-I'+str(win),'-o',str(binary)]
        subprocess.run(command,cwd=directory,check=True)
        subprocess.run([str(binary)],env=dict(os.environ,FASTDESK_VIDEO_TRACE='0'),check=True)

if __name__=='__main__':
    main()
