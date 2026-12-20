busybox stty -F /dev/ttyS5 115200 raw -echo -crtscts
exec timeout 400 busybox nc -l -p 9999 -e sh -c 'cat /dev/ttyS5 & exec cat > /dev/ttyS5'
