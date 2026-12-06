#include "hybrid_native.hpp"
#include <iostream>
#include <iomanip>
int main(){try{
 int id;while(std::cin>>id){double h,hint;hn::Motion m; if(!(std::cin>>h>>hint))return 2;
 for(auto* t:{&m.a,&m.b})for(auto& p:*t)for(double& x:p)if(!(std::cin>>x))return 2;
 for(auto* v:{&m.o,&m.v,&m.wa,&m.wb})for(double& x:*v)if(!(std::cin>>x))return 2;
 hn::Stats parity,integrated;auto a=hn::solve(m,0,h,parity,false,hint),b=hn::solve(m,0,h,integrated,false);
 std::cout<<std::setprecision(17)<<id<<" "<<hn::name(a.status)<<" "<<a.lo<<" "<<a.hi<<" "<<a.nodes<<" "<<a.excluded<<" "<<a.leafs<<" "<<hn::name(b.status)<<" "<<b.lo<<" "<<b.hi<<" "<<integrated.raw<<" "<<integrated.refined<<" "<<integrated.unresolved<<" "<<integrated.interval_nodes<<"\n";
 }
 return std::cin.eof()?0:2;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
