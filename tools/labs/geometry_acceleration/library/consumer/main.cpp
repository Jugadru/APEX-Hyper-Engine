#include <apex_gal.hpp>
#include <iostream>
int main(){
 using namespace apex::gal;
 Session s(Backend::scalar,1);std::size_t n=1;
 Triangle t{{Vec{0,0,0},Vec{1,0,0},Vec{0,1,0}}};
 VehicleView v;v.triangles=&t;v.count=1;
 if(s.prepare(&n,1)!=Status::ok||s.execute(&v,1)!=Status::ok)return 1;
 ResultView r;if(s.result(0,r)!=Status::ok||r.count!=1||r.hit_counts[0]!=1||r.ids[0][0]!=0)return 2;
 if(r.boxes[0][0]!=-1e-7||r.boxes[0][3]!=1.+1e-7)return 3;
 std::cout<<"GAL_LIBRARY_CONSUMER PASS\n";
}
