package main

func main() {
	println("hello from Go on ZDOS")
	c := make(chan int)
	for i := 0; i < 4; i++ {
		go func() { c <- i * i }()
	}
	s := 0
	for i := 0; i < 4; i++ {
		s += <-c
	}
	println("sum", s)
}
