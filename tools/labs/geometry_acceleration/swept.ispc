// GAL-04: binary64, stable triangle ordinal, strict arithmetic.
// Input layout 0 = AoS, 1 = coordinate-major SoA. Output always AoS.
// All rotation constants are computed by the C++ scalar Context.
export void gal_sweep(uniform const double input[], uniform double output[],
                      uniform int count, uniform int layout_soa,
                      uniform const double c[]) {
    foreach(i=0 ... count) {
        double lo[3], hi[3];
        for(uniform int j=0;j<3;++j){lo[j]=c[15];hi[j]=-c[15];}
        double radius=0.0;
        for(uniform int p=0;p<3;++p){
            double x,y,z;
            if(layout_soa!=0){
                x=input[(3*p)*count+i];
                y=input[(3*p+1)*count+i];
                z=input[(3*p+2)*count+i];
            }else{
                x=input[9*i+3*p];
                y=input[9*i+3*p+1];
                z=input[9*i+3*p+2];
            }
            double len=sqrt((x*x+y*y)+z*z);
            radius=radius<len?len:radius;
            double q[3];
            if(c[14]!=0.0){
                double ux=c[5],uy=c[6],uz=c[7];
                double dp=((ux*x+uy*y)+uz*z)*c[4];
                q[0]=(x*c[2]+(uy*z-uz*y)*c[3])+ux*dp;
                q[1]=(y*c[2]+(uz*x-ux*z)*c[3])+uy*dp;
                q[2]=(z*c[2]+(ux*y-uy*x)*c[3])+uz*dp;
            }else{q[0]=x;q[1]=y;q[2]=z;}
            for(uniform int j=0;j<3;++j){
                double value=q[j]+c[8+j];
                lo[j]=value<lo[j]?value:lo[j];
                hi[j]=hi[j]<value?value:hi[j];
            }
        }
        double rotpad=(radius*c[1])*c[0];
        for(uniform int j=0;j<3;++j){
            double pad=(rotpad+c[11+j])+c[16];
            output[6*i+j]=lo[j]-pad;
            output[6*i+j+3]=hi[j]+pad;
        }
    }
}
