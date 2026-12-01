#include <iostream>
 
class Myclass{
public:
	void Greet(){
		std::cout << "Hello World!" << std::endl;
	}
};

int main ()
{
	int *ptr;
	Myclass myClass;
	myClass.Greet();
	#ifdef DEBUG
    // Debug 模式专用代码
    std::cout << "Debug mode enabled\n";
    // 例如更详细的日志输出
	#else
    // Release 模式代码
	#endif
 
    return 0;
}