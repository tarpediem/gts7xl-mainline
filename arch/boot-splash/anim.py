#!/usr/bin/env -S uv run --script
# /// script
# dependencies=["numpy","scipy","pillow","opencv-python-headless"]
# ///
"""RebutOS boot animation: the phoenix of the wallpaper, born from embers, on black.
usage: anim.py OUT.mp4 [scale=0.5] [frame,frame,... -> stills]
Parts: intro 0-3.6 s, loop 3.6-6.0 s (seamless), outro 6.0-7.4 s (into the wallpaper)."""
import sys,subprocess,numpy as np,cv2
from scipy import ndimage as nd
FPS=30;INTRO,LOOP,OUTRO=108,72,42
S=float(sys.argv[2]) if len(sys.argv)>2 else .5
W0,H0=2800,1752;W,H=int(W0*S)//2*2,int(H0*S)//2*2
wall=cv2.imread('wall.jpg')[:,:,::-1].astype(np.float32)/255
rs=np.random.RandomState(4)
# --- points: bright, saturated parts of the bird (coordinates on a 1400x876 grid)
a=cv2.resize(wall,(1400,876),interpolation=cv2.INTER_AREA);mx=a.max(2);sat=mx-a.min(2);yy,xx=np.mgrid[0:876,0:1400]
box=(xx>245)&(xx<1140)&(yy>45)&(yy<625);m=box&(((mx>.42)&(sat>.31))|(mx>.72))
d=nd.gaussian_filter(m.astype(float),9);m2=(d>.2)&box;lab,n=nd.label(m2);sz=nd.sum(m2,lab,range(1,n+1))
m2=nd.binary_dilation(np.isin(lab,1+np.where(sz>.04*sz.max())[0]),iterations=4)
fade=np.clip((622-yy)/60.,0,1)**1.3
w=(m2*(mx**2.0*(.2+sat)**1.3+.010)*fade).ravel();N=110000
i=rs.choice(w.size,N,p=w/w.sum());y,x=np.divmod(i,1400);x=x+rs.rand(N);y=y+rs.rand(N)
C=a[y.astype(int).clip(0,875),x.astype(int).clip(0,1399)]**1.9
lum=C.max(1,keepdims=True);C=C/np.maximum(lum,.2)*np.clip(lum*1.3,.12,1.1)
CX,CY=742.,400.;BASE=np.array([735.,612.])
r1,r2,r3=rs.rand(N),rs.rand(N),rs.normal(0,1,(N,2));ph=rs.rand(N)*2*np.pi;fq=rs.randint(1,4,N)
dx=x-CX;side=np.sign(dx);r=np.clip(np.abs(dx)-42,0,None);u=r/440.
# tail first, then body, then along the wings
rs2=rs.normal(0,1,N)
order=np.clip((612-y)/560.,0,1)*.45+u*.55
ss=lambda t:np.clip(t,0,1)**2*(3-2*np.clip(t,0,1))
EMB=np.array([[1.,.30,.06]]);MAG=np.array([[1.,.10,.55]])
def bird(op,flap):
    """wing pose: op 0 folded .. 1 open, flap in radians at the tip"""
    a_=(1-op)*(-1.25)+flap*u**.9
    k=.30+.70*op;X=CX+side*(np.minimum(np.abs(dx),42)+r*k*np.cos(a_));Y=y-r*k*np.sin(a_)
    return X,Y
ne=900;ex,es,eph,ec=rs.uniform(150,1250,ne),rs.uniform(.6,1.6,ne),rs.rand(ne),rs.rand(ne)
def embers(t,g):
    """rising sparks; period LOOP frames, so the loop is seamless"""
    T=LOOP/FPS;p=(t/T*np.round(es)+eph)%1;Y=880-p*(260+420*ec);X=ex+26*np.sin(2*np.pi*(p*1.5+eph))+(735-ex)*.25*p
    b=np.sin(np.pi*p)**1.2*(.35+.65*ec)*g*(.7+.3*np.sin(2*np.pi*(p*9+ec*5)))
    return X,Y,EMB*(b*1.5)[:,None]
def splat(buf,X,Y,c):
    X=X*S*2-.5;Y=Y*S*2-.5;x0=np.floor(X).astype(int);y0=np.floor(Y).astype(int);fx,fy=X-x0,Y-y0
    for ox,oy,wt in((0,0,(1-fx)*(1-fy)),(1,0,fx*(1-fy)),(0,1,(1-fx)*fy),(1,1,fx*fy)):
        xi,yi=x0+ox,y0+oy;ok=(xi>=0)&(xi<W)&(yi>=0)&(yi<H);ix=yi[ok]*W+xi[ok]
        for k in range(3):buf[:,:,k]+=np.bincount(ix,wt[ok]*c[ok,k],minlength=W*H).reshape(H,W)
def glow(img):
    out=img.copy()
    for div,sg,g in((2,2.0,.55),(8,3.5,.55),(16,7,.45)):
        s=cv2.resize(img,(W//div,H//div),interpolation=cv2.INTER_AREA);s=cv2.GaussianBlur(s,(0,0),sg*max(S*2,1))
        out+=g*cv2.resize(s,(W,H),interpolation=cv2.INTER_LINEAR)
    return out
smoke=cv2.GaussianBlur(cv2.resize(wall,(350,219)),(0,0),6)
def frame(f,trail):
    t=f/FPS;tl=(f-INTRO)/FPS;buf=np.zeros((H,W,3),np.float32)
    st=.55+order*1.55+.35*r1;k=np.clip((t-st)/1.05,0,1) if f<INTRO else np.ones(N);e=1-(1-k)**3
    op=ss((t-1.75)/1.55) if f<INTRO+LOOP else 1.
    # overshoot when the wings open, then a slow beat that starts and ends at rest
    fl=.16*np.exp(-max(0,t-3.0)*2.4)*np.sin((t-3.0)*5.2) if t>3.0 and f<INTRO else 0
    if INTRO<=f<INTRO+LOOP:fl=.075*(1-np.cos(2*np.pi*tl/(LOOP/FPS)))*np.sin(2*np.pi*tl/(LOOP/FPS)-u*.9)
    if f<INTRO:fl=fl*(1-ss((t-3.3)/.3))
    X,Y=bird(op,fl);q=(t*2*np.pi/(LOOP/FPS))
    X=X+.9*np.sin(q*fq+ph);Y=Y+.9*np.cos(q*fq+ph*1.7)
    wv=np.sin(np.pi*k)
    arm=np.floor(r2*3)*2.094+rs2*.35;ang=(1-e)*(7.5+2.5*r1)+arm-ph;rad=wv*(40+190*r1)
    px=BASE[0]+(X-BASE[0])*e+rad*np.cos(ang+ph)*.9;py=BASE[1]+(Y-BASE[1])*e+rad*np.sin(ang+ph)*.45-wv*40*r2
    heat=(1-e**2)[:,None];col=C*(1-heat)+(EMB*(1-r2[:,None]*.6)+MAG*r2[:,None]*.6)*heat
    tw=1+.38*np.sin(q*fq+ph*3);vis=(k>0)*(.10+.90*e**3)
    out=max(0,(f-INTRO-LOOP)/OUTRO) if f>=INTRO+LOOP else 0.
    amp=S*S*4*.62*(1+.9*np.exp(-((t-3.05)/.22)**2))
    splat(buf,px,py,(col*(tw*vis*amp*(1+wv*.25))[:,None]*(1-ss((out-.35)/.5))).astype(np.float32))
    gE=ss(t/.7)*(1-ss((out-.2)/.6));X,Y,c=embers(t,gE);
    eb=np.zeros((H,W,3),np.float32);X2,Y2,_=embers(t-1/FPS,gE);jump=np.abs(Y2-Y)>40
    for q_ in np.linspace(0,1.6,9):
        xx_=X+(X2-X)*q_*~jump;yy_=Y+(Y2-Y)*q_*~jump;splat(eb,xx_,yy_,(c*S*S*4*1.5*(1-q_/1.9)).astype(np.float32))
    # hot core where the bird is born
    h=np.exp(-((t-1.35)/.62)**2)*.70 if f<INTRO else 0
    if h>.01:
        g=np.exp(-(((np.arange(W)/S/2-BASE[0])/95)[None]**2+((np.arange(H)/S/2-BASE[1]+6)/26)[:,None]**2))
        buf+=(h*g)[:,:,None].astype(np.float32)*np.array([1.,.33,.16],np.float32)*.8
    tr=np.maximum(trail*.62,0)+buf if f<INTRO else trail*.35+buf*.65*1.55
    im=glow(np.minimum(tr+eb,6))
    # faint light on the smoke behind the bird
    sm=ss((t-1.6)/1.8)*(.10+.02*np.sin(q))*(1-out)
    im+=cv2.resize(smoke,(W,H))**1.6*sm
    im=1-np.exp(-im*1.25)
    if out:
        o=ss(out/.85);wl=cv2.resize(wall,(W,H),interpolation=cv2.INTER_AREA);im=np.maximum(im*(1-o),0)+wl*o
    return np.clip(im,0,1),tr
if __name__=='__main__' and len(sys.argv)>3 and sys.argv[3]=='tablet':
    # intro, then the second pass of the loop (settled), as one stream without B-frames; key frame at the loop
    tr=np.zeros((H,W,3),np.float32)
    p=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(FPS),'-i','-','-vf','scale=out_color_matrix=bt601:out_range=tv','-c:v','libx264','-profile:v','high','-crf','19','-preset','slow','-tune','fastdecode','-bf','0','-refs','2','-g','600','-sc_threshold','0','-force_key_frames',f'expr:eq(n,{INTRO})','-pix_fmt','yuv420p','-colorspace','smpte170m','-color_range','tv',sys.argv[1]],stdin=subprocess.PIPE)
    for g in range(INTRO+2*LOOP):
        im,tr=frame(g if g<INTRO+LOOP else g-LOOP,tr)
        if INTRO<=g<INTRO+LOOP:continue
        p.stdin.write((np.clip(im+(rs.rand(H,W,1)-.5)/300,0,1)*255+.5).astype(np.uint8).tobytes())
    p.stdin.close();p.wait();sys.exit()
if __name__=='__main__':
    still=[int(v) for v in sys.argv[3].split(',')] if len(sys.argv)>3 else None
    tr=np.zeros((H,W,3),np.float32);n=INTRO+LOOP*2+OUTRO
    p=None if still else subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{H}','-r',str(FPS),'-i','-','-c:v','libx264','-crf','16','-preset','fast','-pix_fmt','yuv420p','-movflags','+faststart',sys.argv[1]],stdin=subprocess.PIPE)
    for g in range(n):
        f=g if g<INTRO+LOOP else (g-LOOP if g>=INTRO+LOOP else g)
        if still is not None and not any(g<=s<=g+6 for s in still):continue
        im,tr=frame(f,tr);dith=(rs.rand(H,W,1)-.5)/255;b=(np.clip(im+dith,0,1)*255+.5).astype(np.uint8)
        if still is None:p.stdin.write(b.tobytes())
        elif g in still:cv2.imwrite(f'still_{g:03d}.png',b[:,:,::-1])
    if p:p.stdin.close();p.wait()
