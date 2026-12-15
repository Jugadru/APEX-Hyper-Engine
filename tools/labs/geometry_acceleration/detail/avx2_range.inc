// avx2: all vector operations preserve scalar operation ordering.
__attribute__((target("avx2,no-fma"),noinline))
static void write_range(const T* in,size_t n,const Motion& m,Box* out){
 constexpr size_t W=4;
 using D=__m256d;
 Context c(m);
 const auto mid=_mm256_set1_pd(c.mid),rate=_mm256_set1_pd(c.rate);
 const auto zero=_mm256_setzero_pd();
 for(size_t k=0;k+W<=n;k+=W){
  alignas(64) double coords[9][W],bounds[6][W];
  for(size_t j=0;j<W;++j)for(size_t q=0;q<9;++q)coords[q][j]=in[k+j][q/3][q%3];
  D lo[3]={_mm256_set1_pd(inf),_mm256_set1_pd(inf),_mm256_set1_pd(inf)};
  D hi[3]={_mm256_set1_pd(-inf),_mm256_set1_pd(-inf),_mm256_set1_pd(-inf)};
  D radius=zero;
  for(int p=0;p<3;++p){
   D x=_mm256_load_pd(coords[3*p]),y=_mm256_load_pd(coords[3*p+1]),z=_mm256_load_pd(coords[3*p+2]);
   D len=_mm256_sqrt_pd((x*x+y*y)+z*z);
   // Intel MIN/MAX pick second on equal, so reverse operands to retain first scalar operand.
   radius=_mm256_max_pd(len,radius);
   D rotated[3]={x,y,z};
   if(c.rot){
    D ux=_mm256_set1_pd(c.u[0]),uy=_mm256_set1_pd(c.u[1]),uz=_mm256_set1_pd(c.u[2]);
    D co=_mm256_set1_pd(c.co),si=_mm256_set1_pd(c.si),om=_mm256_set1_pd(c.om);
    D dotp=((ux*x+uy*y)+uz*z)*om;
    rotated[0]=(x*co+(uy*z-uz*y)*si)+ux*dotp;
    rotated[1]=(y*co+(uz*x-ux*z)*si)+uy*dotp;
    rotated[2]=(z*co+(ux*y-uy*x)*si)+uz*dotp;
   }
   for(int j=0;j<3;++j){
    D q=rotated[j]+_mm256_set1_pd(c.center[j]);
    lo[j]=_mm256_min_pd(q,lo[j]);hi[j]=_mm256_max_pd(q,hi[j]);
   }
  }
  D rotpad=(radius*rate)*mid;
  for(int j=0;j<3;++j){
   D pad=(rotpad+_mm256_set1_pd(c.translation_pad[j]))+_mm256_set1_pd(guard);
   _mm256_store_pd(bounds[j],lo[j]-pad);_mm256_store_pd(bounds[j+3],hi[j]+pad);
  }
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out[k+j]=box;}
 }
 for(size_t k=n/W*W;k<n;++k)out[k]=one(in[k],c);
}
