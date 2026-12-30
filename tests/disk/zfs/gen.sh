#!/C:/APPS/ASH.APP
# gen.sh ZFS DATA: files and folders made, changed, and deleted on
# the ZFS volume (ZFS: its root, /F:); DATA holds big.txt
z=$1
echo "== create"
echo hello > $z/first.txt
cat $z/first.txt
echo "== append"
echo world >> $z/first.txt
cat $z/first.txt
echo "== overwrite"
echo over > $z/first.txt
cat $z/first.txt
echo "== dirs"
mkdir $z/keepdir
mkdir $z/gonedir
mkdir $z/nestdir
mv $z/first.txt $z/keepdir/first.txt
mv $z/keepdir/first.txt $z/keepdir/renamed.txt
mv $z/nestdir $z/keepdir/nestdir
rmdir $z/gonedir
ls $z/
ls $z/keepdir
echo "== big"
cp $2/big.txt $z/big.txt
diff $2/big.txt $z/big.txt && echo BIGSAME
cp $z/big.txt $z/keepdir/big2.txt
echo short > $z/keepdir/big2.txt
cat $z/keepdir/big2.txt
echo "== delete"
rm $z/hello.txt
ls $z/
echo "== open"
echo kept > $z/open.txt
{ mv $z/open.txt $z/moved.txt; rm $z/moved.txt; cat; } < $z/open.txt
{ echo one; mv $z/out.txt $z/out2.txt; echo two; } > $z/out.txt
cat $z/out2.txt
{ echo one; rm $z/out2.txt; cat $2/big.txt; } > $z/out2.txt
ls $z
echo "gen done"
