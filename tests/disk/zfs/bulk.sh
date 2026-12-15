#!/C:/APPS/ASH.APP
# bulk.sh ZFS N: N small files in ZFS/bulk
cd $1 || exit 1
mkdir -p bulk
cd bulk || exit 1
i=1
while [ $i -le $2 ]; do
    echo 8 > "file$i.txt"
    i=$((i + 1))
done
ls | wc -l
echo "bulk done"
