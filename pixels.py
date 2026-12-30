from PIL import Image
from pathlib import Path
import sys
import numpy as np
root=Path(sys.argv[1])
frames={}
for f in sorted(root.glob("*.png")):
    mode,name=f.stem.split("-",1)
    if name in ("expanded","expanded-return","before","menu","restored"):continue
    a=np.asarray(Image.open(f).convert("RGB"))
    y,x=np.nonzero(np.any(a!=0,axis=2))
    if not len(x):
        raise AssertionError("EMPTY "+f.name)
    cx,cy=(int(x.min()+x.max())/2,int(y.min()+y.max())/2)
    g=np.max(a,axis=(1,2))
    cuts=np.flatnonzero(np.diff((g!=0).astype(int))).reshape(-1,2) if g[0]==g[-1]==0 else []
    colors = [a[i+1:j+1].max(axis=(0,1)).tolist() for i,j in cuts]
    print(f.name, a.shape[:2], (x.min().item(),y.min().item(),x.max().item(),y.max().item()), (cx,cy),colors[:5])
    frames[mode,name]=(cx,cy,len(x))
    assert min(x.min(),y.min(),a.shape[1]-x.max(),a.shape[0]-y.max()) >= 24,f.name
    assert len(cuts)==1 if name.startswith("hidden") else len(cuts)>=2
    assert colors[0]==[160,160,165],(name,colors[0])
    if not name.startswith("hidden"):assert colors[-1]==[227,227,227],(name,colors[-1])
for mode in ("light","dark"):
    ps=[frames[mode,"position"+str(i)] for i in range(1,10)]
    assert len({(x,y) for x,y,n in ps})==9
    assert max(n for x,y,n in ps)/min(n for x,y,n in ps)<1.06
    assert 2 < abs(ps[0][0]-frames[mode,"moving"][0]) < abs(ps[0][0]-ps[-1][0])
    assert frames[mode,"live-225"][2] > frames[mode,"live-100"][2]*1.8
    assert frames[mode,"hidden-live-225"][2] > frames[mode,"hidden-live-100"][2]*2
    assert frames[mode,"minute-before"] == frames[mode,"live-225"]
    assert frames[mode,"minute-after"][1] < frames[mode,"minute-before"][1]-90
