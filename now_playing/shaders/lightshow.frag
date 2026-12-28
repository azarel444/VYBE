#include <flutter/runtime_effect.glsl>
// VYBE Lightshow 04: 74 calibrated points, eight cues, shared projective camera.
// Analytic live equivalent of the approved four-pass video renderer.
// All light originates at real aperture positions on the same textured stage.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
uniform float uAlbumColors;
uniform sampler2D uStagePlate;
out vec4 fragColor;
const float TAU=6.28318530718;
const float PI=3.14159265359;
const float PLATE_AR=1671./941.;
float sq(float x){return x*x;}
float ss(float a,float b,float x){return smoothstep(a,b,x);}
float sat(float v){return clamp(v,0.,1.);}
// Mode is explicit, including when art happens to match the default palette.
bool albumMode(){return uAlbumColors>.5;}
vec3 lampColor(vec3 c){
 float v=max(c.r,max(c.g,c.b));
 return c/max(.001,v)*(.70+.27*v);
}
vec3 bankMask(int bank,float side){
 int role=0;
 if(bank==1)role=side<0.?0:1;
 else if(bank==2)role=side<0.?1:2;
 else if(bank==3)role=side<0.?2:0;
 else if(bank==4)role=side<0.?1:2;
 else if(bank==5)role=side<0.?2:1;
 return role==0?vec3(1.,0.,0.):role==1?vec3(0.,1.,0.):vec3(0.,0.,1.);
}
vec3 palette(int i,bool alternate){
 if(i==0)return alternate?vec3(.035,.92,1.):vec3(.045,.40,1.);
 if(i==1)return alternate?vec3(.06,.32,1.):vec3(.82,.035,.32);
 if(i==2)return alternate?vec3(1.,.58,.05):vec3(1.,.065,.015);
 if(i==3)return alternate?vec3(.83,.055,.73):vec3(.16,.09,1.);
 if(i==4)return alternate?vec3(.045,.23,1.):vec3(.01,.77,.64);
 return alternate?vec3(.04,.66,1.):vec3(.73,.045,1.);
}
int groupAt(int i){
 if(i<12)return 0; // ring
 if(i<26)return 1; // diagonal arch
 if(i<38)return 2; // overhead
 if(i<50)return 3; // wing
 if(i<64)return 4; // cluster
 return 5; // floor
}
vec4 lampData(int i){
 if(i<37){
  if(i<18){
   if(i<9){
    if(i<4){
     if(i<2){
      if(i<1){
       return vec4(0.50029922,0.29224230,0.00000000,9.000000);
      }else{
       return vec4(0.56433273,0.31243358,0.09090909,9.000000);
      }
     }else{
      if(i<3){
       return vec4(0.61041293,0.39744952,0.18181818,9.000000);
      }else{
       return vec4(0.63016158,0.49628055,0.27272727,9.000000);
      }
     }
    }else{
     if(i<6){
      if(i<5){
       return vec4(0.61101137,0.60467588,0.36363636,9.000000);
      }else{
       return vec4(0.56373429,0.67587673,0.45454545,9.000000);
      }
     }else{
      if(i<7){
       return vec4(0.50149611,0.70988310,0.54545455,9.000000);
      }else{
       if(i<8){
        return vec4(0.44105326,0.67481403,0.63636364,-9.000000);
       }else{
        return vec4(0.39257929,0.60467588,0.72727273,-9.000000);
       }
      }
     }
    }
   }else{
    if(i<13){
     if(i<11){
      if(i<10){
       return vec4(0.37402753,0.49734325,0.81818182,-9.000000);
      }else{
       return vec4(0.39138241,0.39744952,0.90909091,-9.000000);
      }
     }else{
      if(i<12){
       return vec4(0.43865949,0.31030818,1.00000000,-9.000000);
      }else{
       return vec4(0.06283662,0.17747078,0.00000000,-15.000000);
      }
     }
    }else{
     if(i<15){
      if(i<14){
       return vec4(0.11849192,0.24335813,0.16666667,-13.000000);
      }else{
       return vec4(0.15798923,0.29543039,0.33333333,-11.000000);
      }
     }else{
      if(i<16){
       return vec4(0.19090365,0.33687566,0.50000000,-10.000000);
      }else{
       if(i<17){
        return vec4(0.21723519,0.37194474,0.66666667,-9.000000);
       }else{
        return vec4(0.23937762,0.40276302,0.83333333,-8.000000);
       }
      }
     }
    }
   }
  }else{
   if(i<27){
    if(i<22){
     if(i<20){
      if(i<19){
       return vec4(0.25733094,0.42507970,1.00000000,-7.000000);
      }else{
       return vec4(0.93596649,0.17853348,0.00000000,15.000000);
      }
     }else{
      if(i<21){
       return vec4(0.88150808,0.24442083,0.16666667,13.000000);
      }else{
       return vec4(0.84260922,0.29543039,0.33333333,11.000000);
      }
     }
    }else{
     if(i<24){
      if(i<23){
       return vec4(0.80969479,0.33793836,0.50000000,10.000000);
      }else{
       return vec4(0.78515859,0.37300744,0.66666667,9.000000);
      }
     }else{
      if(i<25){
       return vec4(0.76301616,0.40170032,0.83333333,8.000000);
      }else{
       if(i<26){
        return vec4(0.74625972,0.42507970,1.00000000,7.000000);
       }else{
        return vec4(0.28067026,0.12008502,0.89268293,-9.000000);
       }
      }
     }
    }
   }else{
    if(i<32){
     if(i<29){
      if(i<28){
       return vec4(0.49970078,0.11477152,0.00000000,9.000000);
      }else{
       return vec4(0.71932974,0.12114772,0.89512195,9.000000);
      }
     }else{
      if(i<30){
       return vec4(0.25733094,0.22848034,1.00000000,-9.000000);
      }else{
       if(i<31){
        return vec4(0.32196290,0.22848034,0.73333333,-9.000000);
       }else{
        return vec4(0.38479952,0.22848034,0.47407407,-9.000000);
       }
      }
     }
    }else{
     if(i<34){
      if(i<33){
       return vec4(0.44344704,0.22848034,0.23209877,-9.000000);
      }else{
       return vec4(0.50089767,0.22848034,0.00493827,9.000000);
      }
     }else{
      if(i<35){
       return vec4(0.55834829,0.22848034,0.24197531,9.000000);
      }else{
       if(i<36){
        return vec4(0.61639737,0.22848034,0.48148148,9.000000);
       }else{
        return vec4(0.67983244,0.22848034,0.74320988,9.000000);
       }
      }
     }
    }
   }
  }
 }else{
  if(i<55){
   if(i<46){
    if(i<41){
     if(i<39){
      if(i<38){
       return vec4(0.74326750,0.22848034,1.00493827,9.000000);
      }else{
       return vec4(0.11071215,0.33900106,0.00000000,-8.000000);
      }
     }else{
      if(i<40){
       return vec4(0.14422501,0.34643996,0.00000000,-8.000000);
      }else{
       return vec4(0.11011370,0.48034006,0.50000000,-8.000000);
      }
     }
    }else{
     if(i<43){
      if(i<42){
       return vec4(0.14242968,0.48246546,0.50000000,-8.000000);
      }else{
       return vec4(0.10652304,0.63868225,1.00000000,-8.000000);
      }
     }else{
      if(i<44){
       return vec4(0.13883902,0.63868225,1.00000000,-8.000000);
      }else{
       if(i<45){
        return vec4(0.86295631,0.34537726,0.00000000,8.000000);
       }else{
        return vec4(0.89886296,0.33793836,0.00000000,8.000000);
       }
      }
     }
    }
   }else{
    if(i<50){
     if(i<48){
      if(i<47){
       return vec4(0.86654698,0.48034006,0.50000000,8.000000);
      }else{
       return vec4(0.90065829,0.47502657,0.50000000,8.000000);
      }
     }else{
      if(i<49){
       return vec4(0.86953920,0.63868225,1.00000000,8.000000);
      }else{
       return vec4(0.90365051,0.63549416,1.00000000,8.000000);
      }
     }
    }else{
     if(i<52){
      if(i<51){
       return vec4(0.30221424,0.52709883,0.00000000,-8.000000);
      }else{
       return vec4(0.31597846,0.54622742,0.16666667,-8.000000);
      }
     }else{
      if(i<53){
       return vec4(0.31478157,0.57598300,0.33333333,-8.000000);
      }else{
       if(i<54){
        return vec4(0.30161580,0.58873539,0.50000000,-8.000000);
       }else{
        return vec4(0.28785159,0.57279490,0.66666667,-8.000000);
       }
      }
     }
    }
   }
  }else{
   if(i<64){
    if(i<59){
     if(i<57){
      if(i<56){
       return vec4(0.28904847,0.54303932,0.83333333,-8.000000);
      }else{
       return vec4(0.30221424,0.55791711,1.00000000,-8.000000);
      }
     }else{
      if(i<58){
       return vec4(0.70197487,0.52709883,0.00000000,8.000000);
      }else{
       return vec4(0.71573908,0.54197662,0.16666667,8.000000);
      }
     }
    }else{
     if(i<61){
      if(i<60){
       return vec4(0.71693597,0.57279490,0.33333333,8.000000);
      }else{
       return vec4(0.70257331,0.58660999,0.50000000,8.000000);
      }
     }else{
      if(i<62){
       return vec4(0.68940754,0.57598300,0.66666667,8.000000);
      }else{
       if(i<63){
        return vec4(0.68880910,0.54516472,0.83333333,8.000000);
       }else{
        return vec4(0.70197487,0.55685441,1.00000000,8.000000);
       }
      }
     }
    }
   }else{
    if(i<69){
     if(i<66){
      if(i<65){
       return vec4(0.18491921,0.74282678,0.99245283,-10.000000);
      }else{
       return vec4(0.25194494,0.74282678,0.78113208,-10.000000);
      }
     }else{
      if(i<67){
       return vec4(0.32016756,0.74282678,0.56603774,-10.000000);
      }else{
       if(i<68){
        return vec4(0.39078396,0.74282678,0.34339623,-10.000000);
       }else{
        return vec4(0.46259725,0.74282678,0.11698113,-10.000000);
       }
      }
     }
    }else{
     if(i<71){
      if(i<70){
       return vec4(0.54159186,0.74282678,0.13207547,10.000000);
      }else{
       return vec4(0.61340515,0.74282678,0.35849057,10.000000);
      }
     }else{
      if(i<72){
       return vec4(0.68282466,0.74282678,0.57735849,10.000000);
      }else{
       if(i<73){
        return vec4(0.75164572,0.74282678,0.79433962,10.000000);
       }else{
        return vec4(0.81986834,0.74282678,1.00943396,10.000000);
       }
      }
     }
    }
   }
  }
 }
}
vec2 cue(int k,int bank,float side,float f,vec2 o,float phase){
 if(bank==0){
  float r=atan(o.y-.10,o.x);
  float a=.52;float power=.65;
  if(k==0){a=.78;power=.32;}
  else if(k==1){a=-.45;power=.95;}
  else if(k==2){a=1.48;power=.20;}
  else if(k==3){a=2.06;power=.90;}
  else if(k==4){a=.12;power=.58;}
  else if(k==5){a=-.90;power=.25;}
  else if(k==6){a=2.35;power=.92;}
  return vec2(r+a+.28*sin(phase*3.),power);
 }
 vec2 d=vec2(-side*(.65+.8*f),-.7+.4*f);float power=.88;
 if(bank==1){
  if(k==0){d=vec2(-side*(.5+f),-.95);power=.94;}
  else if(k==1){d=vec2(side*(.60+.8*f),-.32-.25*f);power=.34;}
  else if(k==2){d=vec2(-side*(.40+.8*f),-.7+.9*f);power=.88;}
  else if(k==3){d=vec2(side*(.3+.6*f),-.85);power=.28;}
  else if(k==4){d=vec2(-side*(.82+.2*f),.65-.95*f);power=.84;}
  else if(k==5){d=vec2(-side*(.35+f),-.9);power=.72;}
  else if(k==6){d=vec2(side*(.7+.45*f),.3-.7*f);power=.34;}
 }else if(bank==2){
  d=vec2(-side*(.14+.5*f),-.9);power=.72;
  if(k==0){d=vec2(-side*(.3+.9*f),-1.);power=.56;}
  else if(k==1){d=vec2(side*(.15+.5*f),-.75);power=.30;}
  else if(k==2){d=vec2(-side*(.2+.85*f),-.4-.5*f);power=.76;}
  else if(k==3){d=vec2(side*(.2+.7*f),-.8);power=.40;}
  else if(k==4){d=vec2(-side*(.35+.8*f),-.6);power=.76;}
  else if(k==5){d=vec2(side*(.5+.6*f),-.55);power=.80;}
  else if(k==6){d=vec2(-side*(.5+.8*f),-.9);power=.42;}
 }else if(bank==3){
  d=vec2(-side*1.5,.2-.4*f);power=.65;
  if(k==0){d=vec2(-side*1.5,.7-1.4*f);power=.65;}
  else if(k==1){d=vec2(side*1.5,.22-.44*f);power=.80;}
  else if(k==2){d=vec2(-side*1.5,.25-.5*f);power=.40;}
  else if(k==3){d=vec2(side*1.5,.35-.7*f);power=.75;}
  else if(k==4){d=vec2(-side*1.5,-.65+1.3*f);power=.85;}
  else if(k==5){d=vec2(-side*1.5,.8-1.6*f);power=.65;}
  else if(k==6){d=vec2(side*1.5,.22-.44*f);power=.95;}
 }else if(bank==4){
  d=vec2(-side*.4,.3);power=.70;
  if(k==0)power=.65;else if(k==1)power=.82;else if(k==2)power=.55;
  else if(k==3)power=.90;else if(k==4)power=.73;
  else if(k==5)power=.55;else if(k==6)power=1.;
 }else{
  d=vec2(-side*(.30+.6*f),1.);power=.82;
  if(k==0){d=vec2(-side*(.30+.65*f),1.);power=.58;}
  else if(k==1){d=vec2(side*(.35+.6*f),-.85);power=.75;}
  else if(k==2){d=vec2(-side*(.30+f),.85);power=.83;}
  else if(k==3){d=vec2(side*(.35+.65*f),-.9);power=.65;}
  else if(k==4){d=vec2(-side*(.35+.8*f),.75);power=.72;}
  else if(k==5){d=vec2(side*(.30+.85*f),.8);power=.57;}
  else if(k==6){d=vec2(-side*(.50+.6*f),-.8);power=.75;}
 }
 return vec2(atan(d.y,d.x),power);
}
bool floorAlt(int k){return k!=2 && k!=5 && k!=7;}
vec2 cameraPoint(vec2 p,float ar,float phase){
 float sway=sin(phase),push=sway*sway;
 float zoom=1.045+.205*push;
 float r=-.018*sway;
 vec2 q=p*vec2(ar,1.);
 q=mat2(cos(r),-sin(r),sin(r),cos(r))*q/vec2(ar,1.);
 float w=1.+.045*sway*q.x-.020*push*q.y;
 return q/(zoom*w)+vec2(.105*sway,.045*push+.005*sin(phase*2.));
}
float blob(vec2 p,vec2 extent,float decay){
 vec2 q=p/extent;
 float r=dot(q,q);
 return r<1.?exp(-r*decay)*(1.-ss(.73,1.,r)):0.;
}
float reflection(vec2 p,vec2 center,float rx){
 vec2 q=(p-center)/vec2(rx,.34);
 if(max(abs(q.x),abs(q.y))>1.)return 0.;
 float v=q.y*.5+.5;
 float width=.26+v*.62;
 return exp(-sq(q.x/width)*5.)*(1.-ss(.05,1.,v));
}
void main(){
 float ar=uSize.x/uSize.y;
 float elapsed=mod(uTime/.65,24.);
 float phase=TAU*elapsed/24.;
 vec2 uv=FlutterFragCoord().xy/uSize;
 vec2 p=cameraPoint(vec2(2.*uv.x-1.,1.-2.*uv.y),ar,phase);
 vec2 crop=vec2(min(1.,ar/PLATE_AR),min(1.,PLATE_AR/ar));
 vec2 plateUV=vec2(.5+.5*p.x*crop.x,.5-.5*p.y*crop.y);
 vec3 base=texture(uStagePlate,plateUV).rgb;
 vec2 point=p*vec2(ar,1.);
 float scene=elapsed/3.;
 int k=int(floor(scene)),next=int(mod(float(k+1),8.));
 float blend=ss(.61,1.,fract(scene));
 float hue=elapsed/4.;
 int h=int(floor(hue)),hn=int(mod(float(h+1),6.));
 float fader=ss(.72,1.,fract(hue));
 vec3 A=mix(palette(h,false),palette(hn,false),fader);
 vec3 B=mix(palette(h,true),palette(hn,true),fader);
 vec3 wash=vec3(0.),light=vec3(0.);
 float noise=fract(sin(dot(floor(point*vec2(45.,31.)),vec2(127.1,311.7)))*43758.5453);
 for(int i=0;i<74;i++){
  int bank=groupAt(i);
  vec4 data=lampData(i);
  vec2 origin=vec2((2.*data.x-1.)/crop.x*ar,(1.-2.*data.y)/crop.y);
  float side=sign(data.w),f=data.z,radius=abs(data.w)/941.*2./crop.y;
  vec2 qa=cue(k,bank,side,f,origin,phase);
  vec2 qb=cue(next,bank,side,f,origin,phase);
  float a=qa.x+blend*(mod(qb.x-qa.x+PI,TAU)-PI);
  a+=(bank==1||bank==2||bank==5?.29:.13)*sin(phase*8.+f*.8)*side;
  float wave=.5+.5*cos(phase*24.-f*TAU+(side>=0.?0.:PI*.15));
  float strength=mix(qa.y,qb.y,blend)*(bank==3||bank==4?.68+.32*wave:.47+.53*pow(wave,1.5))*(1.-.16*sin(PI*blend));
  vec3 c=A;
  if(bank==1)c=side<0.?A:B;
  else if(bank==2)c=side<0.?B:A;
  else if(bank==3||bank==4)c=B;
  else if(bank==5)c=mix(floorAlt(k)?B:A,floorAlt(next)?B:A,blend);
  // In album mode, accumulate independent bank intensities before coloring.
  if(albumMode())c=bankMask(bank,side);
  vec2 diff=point-origin;
  // Local incident light on the fixture and its surrounding truss.
  wash+=c*strength*.26*blob(diff,vec2(bank==3?.34:.27,.25),3.8);
  float dist2=dot(diff,diff);
  if(dist2<sq(radius*10.)){
   float d=length(diff)/max(radius,.001);
   float glow=exp(-sq(d/10.)*3.3)*.47*.30;
   float r=sq(d/5.4);
   float core=exp(-r*58.);
   glow+=.92*(.65*core+.32*exp(-r*15.)+.10*exp(-r*3.7));
   light+=(albumMode()?c:mix(c,vec3(1.),.88*core))*strength*glow;
   if(d<1.)light+=(albumMode()?c:mix(c,vec3(1.),.8))*(1.-ss(.55,1.,d*d))*min(1.,strength*.94);
  }
  if(bank==4) continue;
  vec2 axis=vec2(cos(a),sin(a));
  float along=dot(diff,axis);
  float across=abs(dot(diff,vec2(-axis.y,axis.x)));
  float w0=max(.014,radius*2.1),w1=bank==0?.26:.29;
  if(bank==5)w1=.33;
  if(bank==1)w1=.35-.16*f;
  if(bank==3){w0=radius;w1=.065;}
  if(along>=0. && along<3.6 && strength>.09){
   float g=along/3.6;
   float width=mix(w0,w1,g);
   if(across<width){
    float x=across/max(width,.001);
    float core=exp(-23.*x*x),soft=exp(-6.*x*x),halo=exp(-2.2*x*x);
    float fade=(1.-ss(.75,1.,g))*(.72+.28*exp(-g*2.3));
    float alpha=(.85*soft+.50*core+.18*halo)*fade*(.86+.10*noise)*strength*.88*(1.-ss(.78,1.,x));
    light+=(albumMode()?c:mix(c,vec3(1.),.10*core))*alpha;
   }
   float ww=mix(w0*3.7,bank==3?.19:.50,g);
   if(across<ww){
    float x=across/ww;
    wash+=c*strength*.17*exp(-x*x*4.5)*(.85-.50*g)*(1.-ss(.65,1.,g))*(1.-ss(.76,1.,x));
   }
  }
  if(axis.y<-.22){
   float hit=(-.72-origin.y)/axis.y;
   if(hit>.05&&hit<3.2){
    float hx=origin.x+axis.x*hit;
    wash+=c*strength*.35*blob(point-vec2(hx,-.77),vec2(.24+.05*hit,.11),2.5);
    light+=c*strength*.22*reflection(point,vec2(hx,-.92),.10+.03*hit)*(.52+.48*noise);
   }
  }
  if(bank==5){
   wash+=c*strength*.31*blob(diff+vec2(0.,.28),vec2(.19,.35),2.5);
   light+=c*strength*.35*reflection(point,origin-vec2(0.,.32),.10)*(.52+.48*noise);
  }
 }
 wash=clamp(wash,vec3(0.),vec3(1.));
 float lum=dot(base,vec3(.26,.61,.13));
 float mat=pow(max(0.,lum),.88);
 float floorMask=1.-ss(-.72,-.60,p.y);
 float n=.5+.5*sin(point.x*3.+phase*.3)*sin(point.y*5.-phase*.2);
 // In album mode, the photographed stage supplies texture and neutral
 // material only: baked-in stage tints cannot become stray colored lighting.
 vec3 material=albumMode()?vec3(lum/3.):base;
 vec3 b=material*.105+mat*wash*(2.25+.8*floorMask)+wash*(.04+.045*n)*(1.-.72*floorMask);
 vec3 outColor=(b+light)*(1.+.10*sat(uBass));
 if(albumMode()){
  vec3 masks=outColor*.68;
  masks*=min(1.,.90/max(.001,dot(masks,vec3(1.))));
  outColor=masks.r*lampColor(uA)+masks.g*lampColor(uB)+masks.b*lampColor(uC);
 }
 fragColor=vec4(clamp(outColor,0.,1.),1.);
}
