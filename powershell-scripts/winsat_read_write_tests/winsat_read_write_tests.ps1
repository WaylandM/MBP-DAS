# sequential read test
winsat disk -seq -read

# sequential write test
winsat disk -seq -write

# random I/O test
winsat disk -ran -read
winsat disk -ran -write

# target a specific disk
winsat disk -drive D

