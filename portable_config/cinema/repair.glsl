// Local restoration for selected progressive SDR. All thresholds below are
// expressed in 8-bit code values. No temporal state, GPU readback or global
// sharpening. A matched step is a hint, never proof of a coding boundary.
// Luma and chroma are filtered before enlargement, in source pixels.
// Prefer a higher noise floor for HD live action to preserve fine texture.
//!PARAM preserve_texture
//!TYPE DEFINE
//!MINIMUM 0
//!MAXIMUM 1
0

//!HOOK LUMA
//!BIND HOOKED
//!COMPONENTS 1
//!DESC Cinema / texture-aware luma
// Correct only small steps at a coded grid boundary with flat, aligned flanks.
float seam(float phase, float near1, float near2, float far1, float far2, float a, float b) {
    float stepSize=abs(far1);
    float roughness=max(max(abs(near1),abs(near1-near2)),abs(far1-far2));
    float mismatch=max(abs(a-far1),abs(b-far1));
    float inlier=1.0-smoothstep(0.6,2.2,roughness);
    float aligned=1.0-smoothstep(0.65,2.5,mismatch);
    float smallStep=smoothstep(0.9,3.8,stepSize)*(1.0-smoothstep(7.0,14.0,stepSize));
    return phase*0.29*far1*inlier*aligned*smallStep;
}
vec4 hook() {
    float p[25];
    float center = 255.0*HOOKED_tex(HOOKED_pos).r;
    float energy=0.0, variation=0.0, mean=0.0, power=0.0;
    vec3 tensor=vec3(0.0);
    for (int y=0;y<5;++y) {
        for (int x=0;x<5;++x) {
            int n=5*y+x;
            float val = 255.0*HOOKED_texOff(vec2(x-2,y-2)).r - center;
            p[n] = val;
            mean += val;
            power += val*val;
            if (x>0 && y>0) {
                float residual = val-p[n-1]-p[n-5]+p[n-6];
                float dx = val-p[n-1]+p[n-5]-p[n-6];
                float dy = val-p[n-5]+p[n-1]-p[n-6];
                tensor += vec3(dx*dx,dy*dy,dx*dy);
                energy += min(abs(residual), 24.0);
                variation += abs(val-p[n-1])+abs(val-p[n-5]);
            }
        }
    }
    // Robust mixed derivative estimate. Ignore smooth gradients and directional texture.
    float sigma = clamp(energy*0.03916, 0.0, 8.0);
    float variance = max(0.0, power*0.04-mean*mean*0.0016);
    float norm = variance/(sigma*sigma+0.5);
    float inlier = 1.0-(preserve_texture == 1 ? smoothstep(1.4,3.5,norm) : smoothstep(1.6,4.5,norm));
    float scattered = smoothstep(0.34,0.61,energy/(variation+0.2));
    // Reject coherent lines, including edges running diagonally across the grid.
    float spread = max(0.0,tensor.x*tensor.y-tensor.z*tensor.z);
    float trace = tensor.x+tensor.y+0.01;
    float isotropy = smoothstep(0.21,0.68,4.0*spread/(trace*trace));
    float gate = preserve_texture == 1 ? smoothstep(2.5,5.6,sigma) : smoothstep(1.25,3.6,sigma);
    float strength = gate * inlier * scattered * isotropy;
    float radius = max(2.2, 4.2*sigma);
    float acc=0.0, weights=0.0;
    for (int y=-2;y<=2;++y) {
        for (int x=-2;x<=2;++x) {
            float v=p[5*(y+2)+x+2];
            float q=v/radius;
            float weight=1.0/((1.0+0.37*float(x*x+y*y))*(1.0+q*q*q*q));
            acc += weight*v;
            weights += weight;
        }
    }
    float delta = strength * acc / weights;
    vec2 at = mod(floor(HOOKED_pos*HOOKED_size),8.0);
    float bx = at.x==0.0 ? 1.0 : (at.x==4.0 ? 0.55 : 0.0);
    float fx = at.x==7.0 ? 1.0 : (at.x==3.0 ? 0.55 : 0.0);
    float by = at.y==0.0 ? 1.0 : (at.y==4.0 ? 0.55 : 0.0);
    float fy = at.y==7.0 ? 1.0 : (at.y==3.0 ? 0.55 : 0.0);
    float block = seam(bx,p[13],p[14],p[11],p[10],p[6]-p[7],p[16]-p[17])
                + seam(fx,p[11],p[10],p[13],p[14],p[8]-p[7],p[18]-p[17])
                + seam(by,p[17],p[22],p[7],p[2],p[6]-p[11],p[8]-p[13])
                + seam(fy,p[7],p[2],p[17],p[22],p[16]-p[11],p[18]-p[13]);
    delta += clamp(block,-2.5,2.5)*(1.0-strength);
    return vec4((center+clamp(delta,-10.0,10.0))/255.0,0.0,0.0,1.0);
}

//!HOOK CHROMA
//!BIND HOOKED
//!COMPONENTS 2
//!DESC Cinema / texture-aware chroma
vec4 hook() {
    vec2 center = HOOKED_tex(HOOKED_pos).rg;
    vec2 p[9], mean=vec2(0.0);
    float energy=0.0, power=0.0;
    for (int y=0;y<3;++y) {
        for (int x=0;x<3;++x) {
            int i=3*y+x;
            vec2 v=255.0*(HOOKED_texOff(vec2(x-1,y-1)).rg-center);
            p[i]=v;
            mean += v;
            power += dot(v,v);
            if (x>0 && y>0) energy += length(v-p[i-1]-p[i-3]+p[i-4]);
        }
    }
    float sigma = clamp(0.09974*energy,0.0,4.0);
    float variance = (power-dot(mean,mean)/9.0)/18.0;
    float inlier = 1.0-smoothstep(1.8,6.0,variance/(sigma*sigma+0.5));
    float gate = preserve_texture == 1 ? smoothstep(0.9,2.5,sigma) : smoothstep(0.6,2.0,sigma);
    float k = gate*inlier;
    vec2 accum = vec2(0.0);
    float total = 0.0;
    for (int j=0;j<9;++j) {
        float t = dot(p[j],p[j])/max(8.0,31.0*sigma*sigma);
        float wt = 1.0 / (1.0+t*t);
        accum += wt*p[j];
        total += wt;
    }
    return vec4(center+clamp(k*accum/total,vec2(-6.0),vec2(6.0))/255.0,0.0,1.0);
}
