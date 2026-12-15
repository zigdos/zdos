#!/C:/APPS/ASH.APP
# rerun.sh ZFS: each bulk file rewritten, then the folder removed
cd $1/bulk || exit 1
i=1
while [ $i -le 50 ]; do
    echo 9 > "file$i.txt"
    i=$((i + 1))
done
cat file7.txt
cd $1/
rm -r $1/bulk
ls $1/
echo "rerun done"
