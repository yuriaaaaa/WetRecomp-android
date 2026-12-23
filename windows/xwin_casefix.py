# Adds case-variant symlinks to an xwin sysroot for headers the SDK includes with other casing (ObjBase.h, SDKDDKVer.h, ...).
import os,re,sys
import os as _o
X=_o.environ['XWIN']
dirs=[X+'/sdk/include/um',X+'/sdk/include/shared',X+'/sdk/include/ucrt',X+'/crt/include',X+'/sdk/include/winrt']
idx={}
for d in dirs:
    for f in os.listdir(d):
        idx.setdefault(f.lower(),[]).append((d,f))
names=set()
rx=re.compile(rb'#\s*include\s*[<"]([^>"/]+\.h)[>"]',re.I)
for root in sys.argv[1:]:
    for r,_,fs in os.walk(root):
        for f in fs:
            if f.endswith(('.h','.hpp','.cpp','.c','.cc','.inl','.inc')):
                try: data=open(os.path.join(r,f),'rb').read()
                except: continue
                for m in rx.findall(data): names.add(m.decode(errors='ignore'))
# also scan SDK headers themselves
for d in dirs:
    for f in os.listdir(d):
        p=os.path.join(d,f)
        if os.path.isfile(p):
            for m in rx.findall(open(p,'rb').read()): names.add(m.decode(errors='ignore'))
n=0
for name in names:
    c=idx.get(name.lower())
    if not c: continue
    if any(f==name for d,f in c): continue
    d,f=c[0]
    if not os.path.lexists(os.path.join(d,name)): os.symlink(f,os.path.join(d,name)); n+=1
print('links',n)
