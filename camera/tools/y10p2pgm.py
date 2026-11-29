import sys
# usage: y10p2pgm.py in.raw out.pgm W H stride frame_index
fn,out,W,H,stride,idx=sys.argv[1],sys.argv[2],*map(int,sys.argv[3:7])
fs=stride*H
d=open(fn,'rb').read()
n=len(d)//fs
if idx<0: idx+=n
f=d[idx*fs:(idx+1)*fs]
rows=[]
for y in range(H):
    line=f[y*stride:y*stride+W*5//4]
    # drop every 5th byte (LSBs) -> 8-bit MSBs
    rows.append(bytes(b for i,b in enumerate(line) if i%5!=4))
px=b''.join(rows)
open(out,'wb').write(b'P5\n%d %d\n255\n'%(W,H)+px)
print(f"frames={n} frame={idx} mean={sum(px)/len(px):.1f} min={min(px)} max={max(px)}")
