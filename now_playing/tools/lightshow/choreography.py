"""Shared Lightshow fixture cue directions and power."""
import math

def angle(dx,dy):return math.atan2(dy,dx)
def cue(k,g,side,f,x,y,phase):
 side=side or (1 if x>=0 else -1)
 if g=='ring':
  r=angle(x,y-.11)
  turns=[.78,-.45,1.48,2.06,.12,-.90,2.35,.52]
  power=[.32,.95,.20,.90,.58,.25,.92,.65]
  return r+turns[k]+.28*math.sin(phase*3),power[k]
 if g=='arch':
  d=[(-side*(.5+f),-.95),(side*(.60+.8*f),-.32-.25*f),(-side*(.40+.8*f),-.7+.9*f),(side*(.3+.6*f),-.85),(-side*(.82+.2*f),.65-.95*f),(-side*(.35+f),-.9),(side*(.7+.45*f),.3-.7*f),(-side*(.65+.8*f),-.7+.4*f)]
  return angle(*d[k]),[.94,.34,.88,.28,.84,.72,.34,.88][k]
 if g=='over':
  d=[(-side*(.3+.9*f),-1.),(side*(.15+.5*f),-.75),(-side*(.2+.85*f),-.4-.5*f),(side*(.2+.7*f),-.8),(-side*(.35+.8*f),-.6),(side*(.5+.6*f),-.55),(-side*(.5+.8*f),-.9),(-side*(.14+.5*f),-.9)]
  return angle(*d[k]),[.56,.30,.76,.40,.76,.80,.42,.72][k]
 if g=='wing':
  d=[(-side*1.5,.7-1.4*f),(side*1.5,.22-.44*f),(-side*1.5,.25-.5*f),(side*1.5,.35-.7*f),(-side*1.5,-.65+1.3*f),(-side*1.5,.8-1.6*f),(side*1.5,.22-.44*f),(-side*1.5,.2-.4*f)]
  return angle(*d[k]),[.65,.80,.4,.75,.85,.65,.95,.65][k]
 if g=='cluster':
  return angle(-side*.4,.3),[.65,.82,.55,.90,.73,.55,1.,.7][k]
 # Floor units sweep in opposing fans and forward toward the camera.
 d=[(-side*(.30+.65*f),1.),(side*(.35+.6*f),-.85),(-side*(.30+f),.85),(side*(.35+.65*f),-.9),(-side*(.35+.8*f),.75),(side*(.30+.85*f),.8),(-side*(.50+.6*f),-.8),(-side*(.30+.6*f),1.)]
 return angle(*d[k]),[.58,.75,.83,.65,.72,.57,.75,.82][k]
